import { proPrice } from "../lib/pricing";
import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";

const orgId = "00000000-0000-0000-0000-0000000000a1";
for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    test(`${locale} billing ${theme}: usage, cancellation confirmation, checkout disclosures`, async ({ page }, testInfo) => {
      const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).billing;
      await page.setViewportSize(theme === "dark" ? { width: 1280, height: 900 } : { width: 390, height: 844 });
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      await page.context().addCookies([{ name: "swr_session", value: "e2e-fake-session-signing", domain: "127.0.0.1", path: "/" }]);
      await page.route("https://js.tosspayments.com/**", route => route.abort());
      await page.goto(`/${locale}/billing`);
      await expect(page.getByText("25%", { exact: true })).toBeVisible();
      await expect(page.getByText("101%", { exact: true })).toBeVisible();
      await expect(page.getByText(t.linkBasis)).toBeVisible();
      await expect(page.getByText(`${t.overage}: ₩100`, { exact: true })).toBeVisible();
      await expect(page.getByRole("table", { name: t.history })).toBeVisible();
      await expect(page.getByRole("cell", { name: t.paymentStatuses.paid, exact: true })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("billing.png"), fullPage: true });
      let cancellations = 0;
      await page.route(`**/api/orgs/${orgId}/billing/cancel`, async route => {
        cancellations++;
        expect(route.request().headers()["x-csrf-token"]).toBeTruthy();
        return route.fulfill({ json: { tier: "free", status: "canceled" } });
      });
      await page.getByRole("button", { name: t.cancel, exact: true }).click();
      await expect(page.getByRole("group", { name: t.cancelConfirm })).toBeVisible();
      expect(cancellations).toBe(0);
      await page.getByRole("button", { name: t.keepPlan }).click();
      await expect(page.getByRole("group", { name: t.cancelConfirm })).toHaveCount(0);
      await page.getByRole("button", { name: t.cancel, exact: true }).click();
      await page.getByRole("button", { name: t.confirmCancel, exact: true }).click();
      await expect.poll(() => cancellations).toBe(1);
      await page.goto(`/${locale}/billing/checkout?org=${orgId}`);
      await expect(page.getByText(proPrice(t.monthlyPrice), { exact: true })).toBeVisible();
      await expect(page.getByText(t.overageNotice)).toBeVisible();
      await expect(page.getByText(t.merchant)).toBeVisible();
      await expect(page.getByRole("link", { name: t.refundPolicy })).toHaveAttribute("href", new RegExp(`/${locale}/legal/refund$`));
      await expect(page.getByText(new RegExp(`^${t.nextPayment}:`))).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("checkout.png"), fullPage: true });
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
    });
  }
}
