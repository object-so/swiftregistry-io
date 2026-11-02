import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { randomUUID } from "node:crypto";

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    test(`${locale} account/team/settings ${theme}`, async ({ page }, testInfo) => {
      const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
      await page.setViewportSize(theme === "dark" ? { width: 1280, height: 900 } : { width: 390, height: 844 });
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
      await page.goto(`/${locale}/team`);
      await page.getByLabel(t.team.email, { exact: true }).fill("invite@example.com");
      await page.getByRole("button", { name: t.team.invite, exact: true }).click();
      await expect(page.getByText("invite@example.com", { exact: true })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("team.png"), fullPage: true });
      await page.getByRole("button", { name: t.team.cancel }).click();
      await expect(page.getByText("invite@example.com", { exact: true })).toHaveCount(0);
      await page.goto(`/${locale}/invite#token=fixture-invitation`);
      await expect(page.getByRole("status")).toHaveText(t.team.accepted);
      await expect(page).toHaveURL(new RegExp(`/${locale}/invite$`));
      await page.goto(`/${locale}/settings`);
      await page.screenshot({ path: testInfo.outputPath("settings.png"), fullPage: true });
      await page.goto(`/${locale}/account`);
      await page.screenshot({ path: testInfo.outputPath("account.png"), fullPage: true });
      let deletes = 0;
      await page.route("**/api/account", async route => {
        if (route.request().method() === "DELETE") { deletes++; await route.fulfill({ status: 409, json: { status: 409 } }); } else await route.continue();
      });
      await page.getByRole("button", { name: t.account.deleteAccount, exact: true }).click();
      await expect(page.getByRole("dialog", { name: t.account.deleteConfirm })).toBeVisible();
      expect(deletes).toBe(0);
      await page.getByRole("button", { name: t.account.cancel, exact: true }).click();
      await expect(page.getByRole("dialog")).toHaveCount(0);
      await page.getByRole("button", { name: t.account.setup, exact: true }).click();
      await page.getByLabel(t.account.code, { exact: true }).fill("123456");
      await page.getByRole("button", { name: t.account.confirm, exact: true }).click();
      await expect(page.getByRole("region", { name: t.account.recoveryCodes })).toBeVisible();
      await expect(page.getByText("fixture-recovery-9", { exact: true })).toBeVisible();
      await page.goto(`/${locale}/login`);
      await page.getByLabel(t.auth.email, { exact: true }).fill("totp@example.com");
      await page.getByLabel(t.auth.password, { exact: true }).fill("test-password-fixture");
      await page.getByRole("button", { name: t.auth.login, exact: true }).click();
      await expect(page.getByLabel(t.auth.totpCode, { exact: true })).toBeVisible();
      expect((await page.context().cookies()).some(cookie => cookie.name === "swr_session")).toBe(false);
      await page.getByLabel(t.auth.totpCode, { exact: true }).fill("123456");
      await page.getByRole("button", { name: t.auth.login, exact: true }).click();
      await expect(page).toHaveURL(new RegExp(`/${locale}/dashboard$`));
      expect((await page.context().cookies()).some(cookie => cookie.name === "swr_session")).toBe(true);
    });
  }
}

test("unauthenticated invitation returns through login with its fragment", async ({ page }) => {
  const requestURLs: string[] = [];
  page.on("request", request => requestURLs.push(request.url()));
  await page.goto("/en/invite#token=fixture-invitation");
  await expect(page).toHaveURL(/\/en\/login\?next=.*#token=fixture-invitation$/);
  expect(requestURLs.every(url => !url.split("#")[0].includes("fixture-invitation"))).toBe(true);
  await page.getByLabel("Email", { exact: true }).fill("dev@example.com");
  await page.getByLabel("Password", { exact: true }).fill("password-fixture");
  await page.getByRole("button", { name: "Log in", exact: true }).click();
  await expect(page.getByRole("status")).toHaveText("Invitation accepted. Open your dashboard to view the organization.");
  await expect(page).toHaveURL(/\/en\/invite$/);
});
