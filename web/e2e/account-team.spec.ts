import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { randomUUID } from "node:crypto";

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    test(`${locale} account/team/settings ${theme}`, async ({ page }, testInfo) => {
      const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
      const membersTitle = t.team.title;
      await page.setViewportSize(theme === "dark" ? { width: 1280, height: 900 } : { width: 390, height: 844 });
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
      await page.goto(`/${locale}/team`);
      await expect(page.getByRole("heading", { level: 1 })).toHaveText(membersTitle);
      await expect(page).toHaveTitle(`${membersTitle} — Swift Registry`);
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
      await page.getByLabel(`${t.account.totp}: ${t.account.currentPassword}`, { exact: true }).fill("current-password-fixture");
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
      await expect(page).toHaveURL(url => url.pathname === `/${locale}/dashboard` && url.searchParams.get("org") === "00000000-0000-0000-0000-0000000000a1");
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
  await expect(page.getByRole("heading", { level: 1, name: "Organization invitation", exact: true })).toBeVisible();
  await expect(page.getByRole("status")).toHaveText("Invitation accepted. Open your dashboard to view the organization.");
  await expect(page).toHaveURL(/\/en\/invite$/);
});


test("invitation requires verified email and can be retried after verification", async ({ page }) => {
  await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-unverified-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
  await page.goto("/en/invite#token=fixture-invitation");
  await expect(page.getByRole("link", { name: "Request email verification" })).toHaveAttribute("href", "/en/verify-email");
  await expect(page).toHaveURL(/#token=fixture-invitation$/);
  const csrf = await page.request.get("/api/auth/csrf");
  const { token } = await csrf.json();
  const response = await page.request.post("/api/auth/email-verification/confirm", {
    headers: { "X-CSRF-Token": token }, data: { token: "fixture-verification" },
  });
  expect(response.status()).toBe(204);
  await page.reload();
  await expect(page.getByRole("status")).toHaveText("Invitation accepted. Open your dashboard to view the organization.");
});

test("credential enrollment requires a current password for TOTP and a proof intent for passkeys", async ({ page }) => {
  await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
  const csrf = await page.request.get("/api/auth/csrf");
  const { token } = await csrf.json();
  for (const path of ["/api/account/totp/setup", "/api/account/totp/confirm"]) {
    for (const body of [{}, { currentPassword: "wrong-password" }]) {
      const response = await page.request.post(path, { headers: { "X-CSRF-Token": token, "X-Account-User-ID": "00000000-0000-0000-0000-000000000001" }, data: body });
      expect(response.status()).toBe(401);
    }
  }
  for (const path of ["/api/account/passkeys/options", "/api/account/passkeys"]) {
    for (const body of [{}, { currentPassword: "current-password-fixture" }]) {
      const response = await page.request.post(path, { headers: { "X-CSRF-Token": token, "X-Account-User-ID": "00000000-0000-0000-0000-000000000001" }, data: body });
      expect(response.status()).toBe(400);
    }
  }
});


test("TOTP lock survives password login challenge reissues", async ({ page }) => {
  const csrf = await page.request.get("/api/auth/csrf");
  const { token } = await csrf.json();
  for (let attempt = 1; attempt <= 6; attempt++) {
    const login = await page.request.post("/api/auth/login", { headers: { "X-CSRF-Token": token }, data: { email: "totp@example.com", password: "test-password-fixture" } });
    expect(login.status()).toBe(202);
    const secondFactor = await page.request.post("/api/auth/login/totp", { headers: { "X-CSRF-Token": token }, data: { code: attempt === 6 ? "123456" : "invalid" } });
    expect(secondFactor.status()).toBe(401);
  }
});
