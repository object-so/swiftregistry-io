import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { randomUUID } from "node:crypto";

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    for (const width of [390, 768, 1280]) {
      test(`${locale} SSO owner preparation rejection ${theme} ${width}`, async ({ page }, testInfo) => {
        const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).sso;
        await page.setViewportSize({ width, height: 844 });
        await page.addInitScript(value => localStorage.setItem("theme", value), theme);
        await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-sso-unprepared-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
        await page.goto(`/${locale}/sso`);
        const notice = page.getByRole("note");
        await expect(notice).toContainText(t.emergencyPreparation);
        await expect(notice.getByRole("link")).toBeVisible();
        await page.getByRole("button", { name: t.configure, exact: true }).click();
        await page.getByLabel(t.issuer, { exact: true }).fill("https://idp.example.test");
        await page.getByLabel(t.discovery_url, { exact: true }).fill("https://idp.example.test/discovery");
        await page.getByLabel(t.client_id, { exact: true }).fill("fixture-client");
        const secret = page.getByLabel(t.client_secret, { exact: false });
        await secret.fill("fixture-secret-only");
        await page.getByLabel(t.domains, { exact: true }).fill("example.test");
        await page.getByLabel(t.enable, { exact: true }).check();
        await page.getByLabel(t.enforce, { exact: true }).check();
        await page.getByRole("button", { name: t.save, exact: true }).click();
        await expect(page.getByRole("alert").filter({ hasText: t.preparationRequired })).toHaveText(t.preparationRequired);
        await expect(page.getByLabel(t.client_id, { exact: true })).toHaveValue("fixture-client");
        await expect(secret).toHaveValue("fixture-secret-only");
        await expect(page.getByLabel(t.enforce, { exact: true })).toBeChecked();
        const saved = await page.request.get("/api/orgs/00000000-0000-0000-0000-0000000000a1/sso");
        expect(saved.status()).toBe(200);
        expect(await saved.json()).toMatchObject({ enabled: false, enforced: false, has_client_secret: false });
        expect(await page.evaluate(() => document.documentElement.scrollWidth > innerWidth)).toBe(false);
        await page.evaluate(() => window.scrollTo(0, 0));
        await page.screenshot({ path: testInfo.outputPath(`sso-preparation-${locale}-${theme}-${width}.png`), fullPage: true });
        await page.getByRole("alert").filter({ hasText: t.preparationRequired }).scrollIntoViewIfNeeded();
        await notice.scrollIntoViewIfNeeded();
        await page.screenshot({ path: testInfo.outputPath(`sso-preparation-focused-${locale}-${theme}-${width}.png`) });
        await page.getByLabel(t.enforce, { exact: true }).uncheck();
        await page.getByRole("button", { name: t.save, exact: true }).click();
        await expect(page.getByRole("status")).toHaveText(t.saved);
        await expect(notice).toBeVisible();
        await page.getByRole("button", { name: t.configure, exact: true }).click();
        await expect(page.getByLabel(t.client_secret, { exact: false })).toHaveValue("");
      });
    }
  }
}

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    test(`${locale} SSO settings ${theme}`, async ({ page }, testInfo) => {
      const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).sso;
      await page.setViewportSize(theme === "dark" ? { width: 1280, height: 900 } : { width: 390, height: 844 });
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-sso-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
      await page.goto(`/${locale}/sso`);
      await expect(page.getByRole("heading", { name: t.title })).toBeVisible();
      await expect(page.getByText(t.unsupported, { exact: true })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath(`sso-${theme}-${theme === "dark" ? "1280x900" : "390x844"}.png`), fullPage: true });
      await page.getByRole("button", { name: t.configure, exact: true }).click();
      await page.getByLabel(t.issuer, { exact: true }).fill("https://idp.example.com");
      await page.getByLabel(t.discovery_url, { exact: true }).fill("https://idp.example.com/.well-known/openid-configuration");
      await page.getByLabel(t.client_id, { exact: true }).fill("registry");
      await page.getByLabel(t.client_secret, { exact: false }).fill("fixture-client-secret");
      await page.getByLabel(t.domains, { exact: true }).fill("example.com");
      await page.getByLabel(t.enable, { exact: true }).check();
      await page.getByLabel(t.enforce, { exact: true }).check();
      await page.getByRole("button", { name: t.save, exact: true }).click();
      await expect(page.getByRole("status")).toHaveText(t.saved);
      await page.reload();
      await page.getByRole("button", { name: t.configure, exact: true }).click();
      await expect(page.getByLabel(t.enforce, { exact: true })).toBeChecked();
      await expect(page.getByLabel(t.client_secret, { exact: false })).toHaveValue("");
      await expect(page.getByText(t.secretStored)).toBeVisible();
    });
  }
}

for (const locale of ["ko", "en", "ja"] as const) {
  test(`${locale}: SSO login uses the organization slug and preserves locale`, async ({ page }) => {
    const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).auth;
    await page.goto(`/${locale}/login`);
    const expected = new URL("/api/sso/acme/start", page.url());
    if (locale !== "ko") expected.searchParams.set("locale", locale);
    await page.getByRole("button", { name: t.ssoLogin, exact: true }).click();
    const slug = page.getByLabel(t.ssoSlug, { exact: true });
    await slug.fill("acme");
    await page.locator("form").filter({ has: slug }).getByRole("button", { name: t.ssoLogin, exact: true }).click();
    await expect(page).toHaveURL(expected.toString());
  });
}
