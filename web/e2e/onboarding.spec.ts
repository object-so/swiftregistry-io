import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    test(`${locale} onboarding ${theme}: scope → organization → explicit token creation`, async ({ page }, testInfo) => {
      const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
      const o = t.onboarding;
      await page.setViewportSize(theme === "light" ? { width: 390, height: 844 } : { width: 1280, height: 900 });
      await page.addInitScript((value) => localStorage.setItem("theme", value), theme);
      await page.context().addCookies([{ name: "swr_session", value: "e2e-fake-session", domain: "127.0.0.1", path: "/" }]);
      let createdTokens = 0;
      let createdPackages = 0;
      const packageID = "00000000-0000-0000-0000-000000000101";
      const packages = [{ packageID, permission: "publish" }];
      await page.route(/\/api\/orgs\/[^/]+\/(scopes|tokens|packages)$/, async (route) => {
        const request = route.request();
        if (request.url().endsWith("/scopes")) return route.fulfill({ json: [{ name: "onboarding-fixture" }] });
        if (request.url().endsWith("/packages")) {
          if (request.method() === "POST") {
            expect(request.postDataJSON()).toEqual({ scope: "onboarding-fixture", name: "MyPackage", visibility: "public" });
            expect(request.headers()["x-csrf-token"]).toBeTruthy();
            createdPackages++;
            return route.fulfill({ status: 201, json: { id: packageID, scope: "onboarding-fixture", name: "MyPackage", visibility: "public" } });
          }
          return route.fulfill({ json: createdPackages ? [{ id: packageID, scope: "onboarding-fixture", name: "MyPackage", visibility: "public" }] : [] });
        }
        if (request.method() === "POST") {
          expect(request.postDataJSON()).toEqual({ name: "fixture-token", scopes: ["package:read", "package:publish"], packages });
          expect(request.headers()["x-csrf-token"]).toBeTruthy();
          createdTokens++;
          return route.fulfill({ status: 201, json: { id: "fixture-token-id", name: "fixture-token", token: "synthetic-onboarding-token-not-a-credential", scopes: ["package:read", "package:publish"], packages, expiresAt: null, createdAt: "2026-01-01T00:00:00Z" } });
        }
        return route.fulfill({ json: [] });
      });
      await page.goto(`/${locale}/onboarding`);
      await expect(page.getByRole("heading", { name: o.onbWelcomeTitle })).toBeVisible();
      await expect(page.locator("html")).toHaveAttribute("data-theme", theme);
      await page.screenshot({ path: testInfo.outputPath("welcome.png"), fullPage: true });
      await page.getByRole("button", { name: o.onbContinue, exact: true }).click();
      await page.getByLabel(o.scopeNameLabel).fill("onboarding-fixture");
      await expect(page.getByText(o.scopePending)).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("scope.png"), fullPage: true });
      await page.getByRole("button", { name: o.onbContinue, exact: true }).click();
      await page.getByLabel(t.dash.create.orgName, { exact: true }).fill("Onboarding fixture");
      await expect(page.getByLabel(t.dash.create.slug, { exact: true })).toHaveValue("onboarding-fixture");
      await page.screenshot({ path: testInfo.outputPath("organization.png"), fullPage: true });
      const [created] = await Promise.all([
        page.waitForResponse((response) => response.url().endsWith("/api/orgs") && response.request().method() === "POST"),
        page.getByRole("button", { name: t.dash.create.submit, exact: true }).click(),
      ]);
      expect(created.status()).toBe(201);
      await expect(page.getByText(o.noPackages)).toBeVisible();
      expect(createdTokens).toBe(0);
      await page.screenshot({ path: testInfo.outputPath("publish.png"), fullPage: true });
      await page.getByRole("textbox", { name: t.tokens.nameLabel }).fill("fixture-token");
      await expect(page.getByRole("button", { name: t.tokens.create, exact: true })).toBeDisabled();
      const prepare = t.dash.packageManagement.prepare;
      const form = page.getByRole("form", { name: prepare.title });
      await expect(form.getByLabel(prepare.scope, { exact: true })).toHaveValue("onboarding-fixture");
      await form.getByLabel(prepare.name, { exact: true }).fill("MyPackage");
      await form.getByRole("combobox", { name: prepare.visibility }).click();
      await page.getByRole("option", { name: t.dash.packageManagement.public, exact: true }).click();
      await form.getByRole("button", { name: prepare.submit, exact: true }).click();
      expect(createdTokens).toBe(0);
      await page.getByRole("checkbox", { name: "onboarding-fixture.MyPackage", exact: true }).check();
      await expect(page.getByRole("textbox", { name: t.tokens.nameLabel })).toHaveValue("fixture-token");
      await page.getByRole("combobox", { name: `${t.tokens.packageAccess}: onboarding-fixture.MyPackage` }).click();
      await page.getByRole("option", { name: t.tokens.publish, exact: true }).click();
      await page.getByRole("button", { name: t.tokens.create, exact: true }).click();
      await expect(page.getByText("synthetic-onboarding-token-not-a-credential", { exact: true })).toBeVisible();
      expect(createdTokens).toBe(1);
      expect(createdPackages).toBe(1);
      await page.getByRole("button", { name: o.check, exact: true }).click();
      await expect(page.locator("section").filter({ has: page.getByRole("heading", { name: o.registered, exact: true }) }).getByRole("listitem")).toHaveText("onboarding-fixture.MyPackage");
      expect(new URL(page.url()).search).toBe("");
      expect(await page.evaluate(() => Object.values(localStorage).some((value) => String(value).includes("synthetic-onboarding-token")))).toBe(false);
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
    });
  }
}

test("onboarding session guard preserves locale", async ({ page }) => {
  await page.goto("/ja/onboarding");
  await expect(page).toHaveURL(/\/ja\/login$/);
});

test("lost organization response followed by expired-session reconciliation returns to localized login", async ({ page }) => {
  const t = JSON.parse(readFileSync(new URL("../messages/en.json", import.meta.url), "utf8"));
  await page.context().addCookies([{ name: "swr_session", value: "e2e-fake-session", domain: "127.0.0.1", path: "/" }]);
  await page.route("**/api/auth/csrf", (route) => route.fulfill({ json: { token: "n".repeat(32) + "." + "a".repeat(64) } }));
  await page.route("**/api/orgs", (route) => route.fulfill({ status: route.request().method() === "POST" ? 503 : 401, json: { status: route.request().method() === "POST" ? 503 : 401 } }));
  await page.goto("/en/onboarding");
  await page.getByRole("button", { name: t.onboarding.onbContinue, exact: true }).click();
  await page.getByLabel(t.onboarding.scopeNameLabel).fill("fixture-expired");
  await page.getByRole("button", { name: t.onboarding.onbContinue, exact: true }).click();
  await page.getByLabel(t.dash.create.orgName, { exact: true }).fill("Expired fixture");
  await page.getByRole("button", { name: t.dash.create.submit, exact: true }).click();
  await expect(page).toHaveURL(/\/en\/login$/);
});
