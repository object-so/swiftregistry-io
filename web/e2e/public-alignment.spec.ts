import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import type { Dictionary } from "../lib/i18n";

test.use({ hasTouch: true });

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 1280]) {
  const t: Dictionary = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
  test(`${locale} ${theme} ${width}: public console, command copy and login layout`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.goto(`/${locale}`);
    if (width === 1280) await expect(page.getByRole("navigation", { name: t.nav.primaryNavigation, exact: true })).toBeVisible();
    await expect(page.locator("footer").getByRole("link", { name: t.nav.faq, exact: true })).toHaveAttribute("href", `/${locale}/faq`);
    await expect(page.locator("footer").getByRole("link", { name: t.nav.status, exact: true })).toHaveAttribute("href", `/${locale}/status`);
    const terminal = page.getByTestId("hero-terminal");
    await expect(terminal).toContainText(t.home.terminalExample);
    await expect(terminal).toContainText(t.home.terminalOutput);
    const code = terminal.getByRole("region");
    expect(await code.textContent()).toContain("set \\\n  https://registry.swiftregistry.io");
    const command = "swift package-registry set https://registry.swiftregistry.io";
    await terminal.getByRole("button", { name: `${command} ${t.codeBlock.copy}` }).click();
    await expect(terminal.getByRole("button")).toContainText(t.codeBlock.copied);
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(command);
    const consoleButton = page.getByRole("button", { name: t.nav.console, exact: true });
    await consoleButton.focus(); await page.keyboard.press("ArrowDown");
    const entry = page.getByRole("menuitem", { name: t.nav.userConsole, exact: true });
    await expect(entry).toBeFocused(); await expect(entry).toHaveAttribute("href", new RegExp(`/${locale}/dashboard$`));
    await expect(page.getByRole("menuitem", { name: `${t.nav.operatorConsole} ${t.nav.operatorUnavailable}` })).toBeDisabled();
    const menu = await page.getByRole("menu").boundingBox();
    expect(menu!.x).toBeGreaterThanOrEqual(0); expect(menu!.x + menu!.width).toBeLessThanOrEqual(width);
    await page.keyboard.press("Shift+Tab"); await expect(consoleButton).toBeFocused();
    await expect(page.getByRole("menu")).toHaveCount(0);
    await page.screenshot({ path: info.outputPath("home.png"), fullPage: true });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);

    await consoleButton.tap(); await page.getByRole("menuitem", { name: t.nav.userConsole, exact: true }).tap();
    await expect(page).toHaveURL(new RegExp(`/${locale}/login(?:\\?.*)?$`));
    const main = page.getByRole("main");
    await expect(main.getByRole("img", { name: "Swift Registry" })).toHaveAttribute("width", "52");
    const email = page.getByLabel(t.auth.email, { exact: true });
    await expect(email).toBeVisible();
    expect((await email.boundingBox())!.height).toBe(44);
    const sso = page.getByRole("button", { name: t.auth.ssoLogin, exact: true });
    await expect(sso).toHaveAttribute("aria-expanded", "false");
    await sso.click();
    const slug = page.getByLabel(t.auth.ssoSlug, { exact: true });
    await slug.fill("bad/slug"); expect(await slug.evaluate(input => (input as HTMLInputElement).checkValidity())).toBe(false);
    await slug.fill("my-team"); expect(await slug.evaluate(input => (input as HTMLInputElement).checkValidity())).toBe(true);
    await page.screenshot({ path: info.outputPath("login-sso.png"), fullPage: true });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    await page.goBack();
    await expect(page).toHaveURL(new RegExp(`/${locale}$`));
    await expect(page.getByRole("heading", { level: 1 })).toContainText(t.home.title1);

    await page.goto(`/${locale}/pricing`);
    const pro = page.locator(".sr-card").filter({ has: page.getByRole("heading", { name: "Pro", exact: true }) });
    const free = page.locator(".sr-card").filter({ has: page.getByRole("heading", { name: "Free", exact: true }) });
    await expect(pro.getByText("₩9,900", { exact: true })).toBeVisible();
    await expect(pro).toContainText(t.pricing.plans[1].period);
    expect(await pro.evaluate(element => getComputedStyle(element).borderTopColor)).not.toBe(await free.evaluate(element => getComputedStyle(element).borderTopColor));
    await page.screenshot({ path: info.outputPath("pricing.png"), fullPage: true });

    await page.goto(`/${locale}/trust`);
    await expect(page.getByRole("note")).toContainText(t.trust.limit);
    for (const ref of t.trust.refs) await expect(page.getByRole("link", { name: ref.title, exact: true })).toHaveAttribute("href", ref.url);
    await page.screenshot({ path: info.outputPath("trust.png"), fullPage: true });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    await page.goto(`/${locale}/signup`);
    await expect(page.getByRole("main").getByRole("img", { name: "Swift Registry" })).toHaveAttribute("width", "52");
  });
}
