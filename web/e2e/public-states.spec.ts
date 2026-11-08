import { test, expect, expectAnonymousRegistryRequest } from "./public-registry";
import { readFileSync } from "node:fs";
import type { Dictionary } from "../lib/i18n";

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 1280]) {
  const t: Dictionary = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
  test.describe(`${locale} ${theme} ${width}`, () => {
    test.use({ viewport: { width, height: width === 390 ? 844 : 900 } });
    for (const fixture of ["empty", "unavailable", "limited", "withdrawn", "missing", "private", "missing-version"] as const) {
      test(`REG-UI-${fixture}`, async ({ page }, info) => {
        await page.addInitScript(value => localStorage.setItem("theme", value), theme);
        const path = fixture === "withdrawn" ? "/acme/withdrawn/1.0.0" : fixture === "missing-version" ? "/acme/widgets/9.9.9" : `/acme/${fixture}`;
        const response = await page.goto(`/${locale}/packages${path}`);
        const main = page.getByRole("main");
        if (["missing", "private", "missing-version"].includes(fixture)) {
          expect(response?.status()).toBe(404); await expect(main.locator("h1")).toBeVisible();
          await expect(main).not.toContainText("DesignTokens");
        } else if (fixture === "empty") {
          await expect(main.getByRole("heading", { level: 1 })).toHaveText("acme.empty");
          await expect(main.getByText(t.signingUI.unavailable, { exact: true })).toBeVisible();
          await expect(main.getByRole("alert")).toHaveCount(0);
        } else if (fixture === "withdrawn") {
          await expect(main.getByText(t.releaseDetail.withdrawnBody, { exact: true })).toBeVisible();
          await expect(main.getByRole("link", { name: t.package.releases, exact: true })).toHaveAttribute("href", `/${locale}/packages/acme/withdrawn#releases`);
        } else {
          await expect(main.getByRole("alert")).toContainText(fixture === "limited" ? t.releaseDetail.rateLimited : t.appError.body);
          await expect(main.getByRole("button", { name: t.appError.retry, exact: true })).toBeEnabled();
        }
        expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
        await page.screenshot({ path: info.outputPath("state.png"), animations: "disabled", fullPage: true });
      });
    }
    test("REG-UI-retry loading and actual recovery do not duplicate a request", async ({ page }, info) => {
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      let requests = 0; let finish = () => {};
      const gate = new Promise<void>(resolve => { finish = resolve; });
      await page.route("https://registry.example.test/acme/unavailable", async route => {
        await expectAnonymousRegistryRequest(route.request()); expect(route.request().method()).toBe("GET"); requests++;
        await gate;
        await route.fulfill({ status: 200, headers: { "Content-Type": "application/json", "Content-Version": "1", "Access-Control-Expose-Headers": "Content-Version", "Access-Control-Allow-Origin": `http://127.0.0.1:${process.env.E2E_PORT ?? 3100}` },
          body: JSON.stringify({ metadata: { id: "acme.unavailable" }, releases: { "1.2.0": { url: "https://registry.example.test/acme/unavailable/1.2.0" } } }) });
      });
      try {
        await page.goto(`/${locale}/packages/acme/unavailable`, { waitUntil: "networkidle" });
        await expect(page.getByRole("main").getByRole("alert")).toBeVisible(); expect(requests).toBe(0);
        await page.getByRole("button", { name: t.appError.retry, exact: true }).click();
        await expect(page.getByRole("main")).toHaveAttribute("aria-busy", "true");
        await expect(page.getByRole("main").getByRole("status")).toHaveText(t.signingUI.loading);
        await expect(page.getByRole("button", { name: t.appError.retry, exact: true })).toHaveCount(0);
        await page.screenshot({ path: info.outputPath("loading.png"), animations: "disabled", fullPage: true });
        finish();
        await expect(page.getByRole("main").getByRole("link", { name: "1.2.0", exact: true })).toBeVisible();
        await expect(page.getByRole("main")).toHaveAttribute("aria-busy", "false"); expect(requests).toBe(1);
      } finally { finish(); }
    });
  });
}
