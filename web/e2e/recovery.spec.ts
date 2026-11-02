import { test, expect, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";

test.use({ trace: "off", video: "off" });
const dictionary = (locale: string) => JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
async function capabilities(page: Page, enabled = true) {
  await page.route("**/api/auth/capabilities", (route) => route.fulfill({
    json: { passwordReset: enabled, emailVerification: enabled }, headers: { "Cache-Control": "no-store" },
  }));
}
async function privatePage(page: Page, path: string) {
  const response = await page.goto(path);
  expect(response?.headers()["referrer-policy"]).toBe("no-referrer");
  expect(response?.headers()["cache-control"]).toContain("no-store");
  await expect(page.locator('meta[name="robots"]')).toHaveAttribute("content", /noindex/);
  await expect.poll(() => page.evaluate(() => location.hash + location.search)).toBe("");
}
async function privateMemory(page: Page, secret: string) {
  const leaked = await page.evaluate((value) => [
    document.body.textContent, location.href, document.cookie,
    ...Object.values(localStorage), ...Object.values(sessionStorage),
  ].some((item) => item?.includes(value)), secret);
  expect(leaked).toBe(false);
}

for (const locale of ["ko", "en", "ja"]) {
  const dict = dictionary(locale), t = dict.recovery;
  for (const theme of ["dark", "light"] as const) {
    test(`${locale} ${theme}: reset requires explicit submit and keeps secrets out of address/DOM/storage`, async ({ page }) => {
      await page.setViewportSize(theme === "light" ? { width: 390, height: 844 } : { width: 1280, height: 900 });
      await page.emulateMedia({ colorScheme: theme });
      await capabilities(page);
      const secret = "fixture-ui-reset-secret", password = "fixture-ui-password-value";
      let count = 0, correct = false, csrf = false;
      await page.route("**/api/auth/password-reset/confirm", async (route) => {
        count += 1;
        const body = route.request().postDataJSON();
        correct = body.token === secret && body.newPassword === password;
        csrf = Boolean(route.request().headers()["x-csrf-token"]);
        await route.fulfill({ status: 204 });
      });
      await privatePage(page, `/${locale}/reset-password#token=${secret}`);
      await expect(page.getByLabel(t.newPassword, { exact: true })).toBeVisible();
      expect(count).toBe(0);
      await privateMemory(page, secret);
      await page.screenshot({ path: test.info().outputPath(`reset-${locale}-${theme}.png`), fullPage: true });
      await page.getByLabel(t.newPassword, { exact: true }).fill(password);
      await page.getByLabel(t.confirmPassword, { exact: true }).fill(password);
      await page.getByLabel(t.confirmPassword, { exact: true }).press("Enter");
      await expect(page.getByRole("status")).toHaveText(t.resetDone);
      expect(count).toBe(1); expect(correct).toBe(true); expect(csrf).toBe(true);
      await expect(page.getByLabel(t.newPassword, { exact: true })).toHaveCount(0);
      await expect(page).toHaveURL(new RegExp(`/${locale}/reset-password$`));
      await privateMemory(page, secret); await privateMemory(page, password);
      await expect(page.getByRole("link", { name: t.backLogin })).toHaveAttribute("href", `/${locale}/login`);
    });

    test(`${locale} ${theme}: forgot request stays generic and does not jump to reset`, async ({ page }) => {
      await page.setViewportSize(theme === "light" ? { width: 390, height: 844 } : { width: 1280, height: 900 });
      await page.emulateMedia({ colorScheme: theme });
      await capabilities(page);
      let count = 0, correct = false;
      await page.route("**/api/auth/password-reset/request", async (route) => {
        count += 1; correct = route.request().postDataJSON().email === "unknown@example.test"
          && Boolean(route.request().headers()["x-csrf-token"]);
        await route.fulfill({ status: 202 });
      });
      await privatePage(page, `/${locale}/forgot-password`);
      await expect(page.getByLabel(dict.auth.email)).toBeVisible();
      await page.screenshot({ path: test.info().outputPath(`forgot-${locale}-${theme}.png`), fullPage: true });
      await page.getByLabel(dict.auth.email).fill("unknown@example.test");
      await page.getByLabel(dict.auth.email).press("Enter");
      await expect(page.getByRole("status")).toHaveText(t.accepted);
      expect(count).toBe(1); expect(correct).toBe(true);
      await expect(page.getByText("unknown@example.test", { exact: true })).toHaveCount(0);
      await expect(page).toHaveURL(new RegExp(`/${locale}/forgot-password$`));
    });

    test(`${locale} ${theme}: verification link is not consumed on GET and reload cannot replay it`, async ({ page }) => {
      await page.setViewportSize(theme === "light" ? { width: 390, height: 844 } : { width: 1280, height: 900 });
      await page.emulateMedia({ colorScheme: theme });
      await capabilities(page);
      let posts = 0, lookups = 0, correct = false;
      await page.route("**/api/auth/email-verification", async (route) => {
        lookups += 1; await route.fulfill({ status: 401, json: { title: "Unauthorized", status: 401 } });
      });
      await page.route("**/api/auth/email-verification/confirm", async (route) => {
        posts += 1; correct = route.request().postDataJSON().token === "fixture-ui-verify-secret"
          && Boolean(route.request().headers()["x-csrf-token"]);
        await route.fulfill({ status: 204 });
      });
      await privatePage(page, `/${locale}/verify-email#token=fixture-ui-verify-secret`);
      await expect(page.getByRole("button", { name: t.verifySubmit, exact: true })).toBeVisible();
      expect(posts).toBe(0); expect(lookups).toBe(0);
      await privateMemory(page, "fixture-ui-verify-secret");
      await page.screenshot({ path: test.info().outputPath(`verify-${locale}-${theme}.png`), fullPage: true });
      await page.getByRole("button", { name: t.verifySubmit, exact: true }).focus();
      await page.keyboard.press("Enter");
      await expect(page.getByRole("status")).toHaveText(t.verificationDone);
      expect(posts).toBe(1); expect(correct).toBe(true);
      await page.reload();
      await expect(page).toHaveURL(new RegExp(`/${locale}/login$`));
      expect(posts).toBe(1);
    });
    test(`${locale} ${theme}: verification request uses only the authenticated current email`, async ({ page }) => {
      await page.setViewportSize(theme === "light" ? { width: 390, height: 844 } : { width: 1280, height: 900 });
      await page.emulateMedia({ colorScheme: theme });
      await capabilities(page);
      await page.route("**/api/auth/email-verification", (route) => route.fulfill({ json: { email: "current@example.test", verifiedAt: null } }));
      let correct = false;
      await page.route("**/api/auth/email-verification/request", async (route) => {
        correct = Object.keys(route.request().postDataJSON()).length === 0 && Boolean(route.request().headers()["x-csrf-token"]);
        await route.fulfill({ status: 202 });
      });
      await privatePage(page, `/${locale}/verify-email`);
      await expect(page.getByText("current@example.test", { exact: true })).toBeVisible();
      await page.screenshot({ path: test.info().outputPath(`verify-request-${locale}-${theme}.png`), fullPage: true });
      await page.getByRole("button", { name: t.sendVerification, exact: true }).click();
      await expect(page.getByRole("status")).toHaveText(t.accepted);
      expect(correct).toBe(true);
      await expect(page.getByText("current@example.test", { exact: true })).toHaveCount(0);
    });
  }
}

test("disabled capability hides the login link and direct recovery routes", async ({ page }) => {
  const dict = dictionary("en"), t = dict.recovery;
  await capabilities(page, false);
  let posts = 0;
  page.on("request", (request) => { if (request.method() === "POST") posts += 1; });
  await page.goto("/en/login");
  await expect(page.getByRole("link", { name: t.forgotTitle, exact: true })).toHaveCount(0);
  for (const path of ["forgot-password", "reset-password", "verify-email"]) {
    await privatePage(page, `/en/${path}#token=fixture-ui-disabled-secret`);
    await expect(page.getByRole("status")).toHaveText(t.unavailable);
    await expect(page.getByRole("main").getByRole("button")).toHaveCount(0);
    await privateMemory(page, "fixture-ui-disabled-secret");
  }
  expect(posts).toBe(0);
});


test("privacy headers also protect wrong-host recovery redirects", async ({ request }) => {
  for (const locale of ["ko", "en", "ja"]) {
    for (const path of ["forgot-password", "reset-password", "verify-email"]) {
      const response = await request.get(`/${locale}/${path}`, { headers: { Host: "swiftregistry.io" }, maxRedirects: 0 });
      expect(response.status()).toBe(307);
      expect(response.headers()["referrer-policy"]).toBe("no-referrer");
      expect(response.headers()["cache-control"]).toContain("no-store");
    }
  }
});
