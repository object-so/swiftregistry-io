import { test, expect } from "@playwright/test";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    test(`${locale} observe and integrate ${theme}`, async ({ page }, testInfo) => {
      const dictionary = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
      const t = dictionary.dash.observation;
      await page.setViewportSize(theme === "dark" ? { width: 1280, height: 900 } : { width: 390, height: 844 });
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      await page.context().addCookies([{ name: "swr_session", value: `e2e-observe-integrate-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
      const fit = async () => expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
      await page.goto(`/${locale}/dashboard/analytics`);
      await expect(page.getByRole("heading", { name: t.daily, exact: true })).toBeVisible();
      await expect(page.getByRole("img", { name: t.daily })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("analytics.png"), fullPage: true }); await fit();
      await page.goto(`/${locale}/dashboard/security`);
      await expect(page.getByText(t.scanStatuses.no_dependency_information, { exact: false })).toBeVisible();
      await expect(page.getByText("Fixture dependency advisory", { exact: true })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("security.png"), fullPage: true }); await fit();
      await page.goto(`/${locale}/dashboard/webhooks`);
      await expect(page.getByRole("heading", { name: t.eventLabel, exact: true })).toBeVisible();
      await page.getByRole("button", { name: t.create, exact: true }).click();
      const dialog = page.getByRole("dialog", { name: t.create });
      await expect.poll(() => dialog.evaluate(node => { const box = node.getBoundingClientRect(); return Math.abs(box.left + box.right - document.documentElement.clientWidth); })).toBeLessThanOrEqual(2);
      await dialog.getByLabel(t.url).fill("https://hooks.example.com/registry");
      await dialog.getByRole("button", { name: t.save, exact: true }).click();
      await expect(dialog).toHaveCount(0);
      await expect(page.getByTestId("webhook-secret")).toHaveText("Zml4dHVyZS1vbmx5LXdlYmhvb2stc2VjcmV0LTAwMDE=");
      await page.screenshot({ path: testInfo.outputPath("webhooks.png"), fullPage: true }); await fit();
      await page.getByRole("button", { name: t.dismiss, exact: true }).click();
      await page.reload();
      await expect(page.getByText("https://hooks.example.com/registry", { exact: true })).toBeVisible();
      await expect(page.getByTestId("webhook-secret")).toHaveCount(0);
      await page.getByRole("button", { name: t.test, exact: true }).click();
      await expect(page.getByRole("status")).toHaveText(t.queued);
      await page.goto(`/${locale}/dashboard/notifications`);
      const toggle = page.getByLabel(t.events["release.published"], { exact: true });
      await expect(toggle).not.toBeChecked();
      await toggle.check();
      await page.getByRole("button", { name: t.save, exact: true }).click();
      await expect(page.getByRole("status")).toHaveText(t.saved);
      await page.reload(); await expect(toggle).toBeChecked();
      await page.screenshot({ path: testInfo.outputPath("notifications.png"), fullPage: true }); await fit();
    });
  }
}
