import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import type { Dictionary } from "../lib/i18n";

test.use({ hasTouch: true });
for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 768, 1280]) {
  const t: Dictionary = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
  test(`${locale} ${theme} ${width}: grouped console navigation and mobile focus`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.context().addCookies([{ name: "swr_session", value: "e2e-packages-signing-foundation-575", domain: "127.0.0.1", path: "/" }]);
    const errors: string[] = []; page.on("pageerror", error => errors.push(error.message));
    await page.goto(`/${locale}/dashboard`);
    await expect(page).toHaveURL(url => url.pathname === `/${locale}/dashboard` && url.searchParams.get("org") === "00000000-0000-0000-0000-0000000000a1");
    if (width < 1024) {
      const trigger = page.getByRole("button", { name: `${t.dash.navigation}: ${t.dash.nav.home}`, exact: true });
      await expect(trigger).toBeEnabled();
      await trigger.focus(); await page.keyboard.press(width === 768 ? "ArrowDown" : "Enter");
      const dialog = page.getByRole("dialog", { name: t.dash.navigation });
      await expect(dialog).toBeVisible();
      const nav = dialog.getByRole("navigation", { name: t.dash.navigation });
      await expect(nav.getByRole("link")).toHaveCount(20);
      await expect(nav.locator('[aria-current="page"]')).toBeFocused();
      for (const title of Object.values(t.dash.sections)) await expect(dialog.getByRole("heading", { name: title, exact: true })).toHaveCount(1);
      const box = await dialog.boundingBox();
      expect(box!.x).toBeGreaterThanOrEqual(0); expect(box!.x + box!.width).toBeLessThanOrEqual(width);
      expect(box!.y).toBeGreaterThanOrEqual(0); expect(box!.y + box!.height).toBeLessThanOrEqual(width === 390 ? 844 : 900);
      await page.keyboard.press("Shift+Tab"); await page.keyboard.press("Shift+Tab");
      expect(await dialog.evaluate(node => node.contains(document.activeElement))).toBe(true);
      await page.screenshot({ path: info.outputPath("mobile-menu.png"), fullPage: false });
      await page.keyboard.press("Escape"); await expect(dialog).toHaveCount(0); await expect(trigger).toBeFocused();
      expect(await page.evaluate(() => document.body.style.overflow)).toBe("");
      await page.getByRole("button", { name: t.actions.theme, exact: true }).tap();
      const opposite = theme === "dark" ? "light" : "dark";
      await expect(page.locator("html")).toHaveAttribute("data-theme", opposite);
      await trigger.tap(); await dialog.getByRole("link", { name: t.dash.nav.certificates, exact: true }).tap();
      await expect(page).toHaveURL(new RegExp(`/${locale}/dashboard/signing/certificates\\?org=00000000-0000-0000-0000-0000000000a1$`));
      await expect(dialog).toHaveCount(0);
      await page.goBack();
      await expect(page).toHaveURL(url => url.pathname === `/${locale}/dashboard` && url.searchParams.get("org") === "00000000-0000-0000-0000-0000000000a1");
      await expect(page.getByRole("combobox", { name: t.dash.memberships, exact: true })).toContainText("Acme");
      await trigger.tap();
      await page.setViewportSize({ width: 1280, height: 900 });
      await expect(dialog).toHaveCount(0);
      const desktop = page.getByRole("navigation", { name: t.dash.navigation });
      await expect(desktop.locator('[aria-current="page"]')).toBeFocused();
      const toggle = page.getByRole("button", { name: t.actions.theme, exact: true });
      await expect(toggle).toHaveAttribute("aria-pressed", String(opposite === "light"));
      await toggle.click(); await expect(page.locator("html")).toHaveAttribute("data-theme", theme);
      await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    } else {
      const nav = page.getByRole("navigation", { name: t.dash.navigation });
      await expect(nav.getByRole("link")).toHaveCount(20);
      await page.goto(`/${locale}/dashboard/signing/certificates/ca-cert`);
      await expect(nav.getByRole("link", { name: t.dash.nav.certificates, exact: true })).toHaveAttribute("aria-current", "page");
      await page.goto(`/${locale}/dashboard/signing/releases/00000000-0000-0000-0000-0000000000a1/acme/kit?version=1.0.0`);
      await expect(nav.getByRole("link", { name: t.dash.nav.signing, exact: true })).toHaveAttribute("aria-current", "page");
      await page.goto(`/${locale}/account`);
      await expect(nav.getByRole("link", { name: t.dash.nav.account, exact: true })).toBeInViewport();
    }
    await page.screenshot({ path: info.outputPath("console.png"), fullPage: true });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    expect(errors).toEqual([]);
  });
}

test("mobile menu cancellation retains a draft without issuing a token", async ({ page }) => {
  const t: Dictionary = JSON.parse(readFileSync(new URL("../messages/en.json", import.meta.url), "utf8"));
  await page.setViewportSize({ width: 390, height: 844 });
  await page.context().addCookies([{ name: "swr_session", value: "e2e-packages-signing-foundation-575-draft", domain: "127.0.0.1", path: "/" }]);
  let writes = 0; page.on("request", request => { if (request.url().includes("/api/orgs/") && request.method() !== "GET") writes++; });
  await page.goto("/en/tokens");
  const input = page.getByRole("textbox", { name: t.tokens.nameLabel });
  await input.fill("unsent-draft");
  await page.getByRole("button", { name: `${t.dash.navigation}: ${t.dash.nav.tokens}`, exact: true }).tap();
  await expect(page.getByRole("dialog", { name: t.dash.navigation })).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(input).toHaveValue("unsent-draft"); expect(writes).toBe(0);
});

test("unauthenticated detail entry keeps the localized session guard", async ({ page }) => {
  const t: Dictionary = JSON.parse(readFileSync(new URL("../messages/ja.json", import.meta.url), "utf8"));
  await page.goto("/ja/dashboard/signing/certificates/ca-cert");
  await expect(page).toHaveURL(/\/ja\/login$/);
  await expect(page.getByRole("navigation", { name: t.dash.navigation })).toHaveCount(0);
});

test("mobile menu remains disabled until its keyboard handlers are hydrated", async ({ page }) => {
  const t: Dictionary = JSON.parse(readFileSync(new URL("../messages/en.json", import.meta.url), "utf8"));
  await page.setViewportSize({ width: 390, height: 844 });
  await page.context().addCookies([{ name: "swr_session", value: "e2e-packages-signing-hydration", domain: "127.0.0.1", path: "/" }]);
  let releaseScripts!: () => void;
  const scriptsReady = new Promise<void>(resolve => { releaseScripts = resolve; });
  await page.route("**/_next/static/**/*.js", async route => { await scriptsReady; await route.continue(); });
  try {
    await page.goto("/en/dashboard", { waitUntil: "commit" });
    const trigger = page.getByRole("button", { name: `${t.dash.navigation}: ${t.dash.nav.home}`, exact: true });
    await expect(trigger).toBeVisible();
    await expect(trigger).toBeDisabled();
    releaseScripts();
    await expect(trigger).toBeEnabled();
    await trigger.focus(); await page.keyboard.press("Enter");
    await expect(page.getByRole("dialog", { name: t.dash.navigation })).toBeVisible();
  } finally {
    releaseScripts();
    await page.unrouteAll({ behavior: "wait" });
  }
});
