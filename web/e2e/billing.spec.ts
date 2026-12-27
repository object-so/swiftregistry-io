import { proPrice } from "../lib/pricing";
import { test, expect, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import { expectScreen, expectVariant, screenCases, useScreen } from "./screen";

const orgId = "00000000-0000-0000-0000-0000000000a1";
async function billingPost(page: Page, action: string, body = {}) {
  const csrf = await page.request.get("/api/auth/csrf");
  expect(csrf.ok()).toBe(true);
  const { token } = await csrf.json();
  const response = await page.request.post(`/api/orgs/${orgId}/billing/${action}`, { data: body, headers: { "X-CSRF-Token": token } });
  expect(response.ok()).toBe(true);
  return response.json();
}
for (const locale of ["ko", "en", "ja"] as const) {
  for (const { theme, width, height } of screenCases.filter(item => item.locale === locale)) {
    test(`${locale} billing ${theme} ${width}x${height}: usage, cancellation confirmation, checkout disclosures`, async ({ page }, testInfo) => {
      const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).billing;
      const title = page.getByRole("heading", { name: t.title, exact: true });
      await useScreen(page, { theme, width, height });
      await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-billing-${locale}-${theme}-${width}-${testInfo.retry}`, domain: "127.0.0.1", path: "/" }]);
      await page.route("https://js.tosspayments.com/**", route => route.abort());
      await page.goto(`/${locale}/billing`);
      await expectVariant(page, locale, theme);
      await expect(page.getByText("25%", { exact: true })).toBeVisible();
      await expect(page.getByText("101%", { exact: true })).toBeVisible();
      await expect(page.getByText(t.linkBasis)).toBeVisible();
      await expect(page.getByText(`${t.overage}: ₩100`, { exact: true })).toBeVisible();
      await expect(page.getByRole("table", { name: t.history })).toBeVisible();
      await expect(page.getByRole("cell", { name: t.paymentStatuses.paid, exact: true })).toBeVisible();
      await expectScreen(page, title);
      await page.screenshot({ path: testInfo.outputPath("billing.png"), fullPage: true });
      let cancellations = 0;
      page.on("request", request => {
        if (request.url().endsWith(`/api/orgs/${orgId}/billing/cancel`)) {
          cancellations++;
          expect(request.headers()["x-csrf-token"]).toBeTruthy();
        }
      });
      await page.getByRole("button", { name: t.cancel, exact: true }).click();
      await expect(page.getByRole("group", { name: t.cancelConfirm })).toBeVisible();
      await expectScreen(page, title);
      expect(cancellations).toBe(0);
      await page.getByRole("button", { name: t.keepPlan }).click();
      await expect(page.getByRole("group", { name: t.cancelConfirm })).toHaveCount(0);
      await page.getByRole("button", { name: t.cancel, exact: true }).click();
      await page.getByRole("button", { name: t.confirmCancel, exact: true }).click();
      await expect.poll(() => cancellations).toBe(1);
      await expect(page.getByText(`PRO · ${t.statuses.canceled}`, { exact: true })).toBeVisible();
      await expect(page.getByText(new RegExp(`^${t.serviceEnd}:`))).toBeVisible();
      const resume = page.getByRole("link", { name: t.confirmResumeAction, exact: true });
      await expect(resume).toHaveAttribute("href", `/${locale}/billing/checkout?org=${orgId}`);
      expect((await resume.boundingBox())!.height).toBeGreaterThanOrEqual(44);
      await expectScreen(page, title);
      await page.evaluate(() => window.scrollTo({ top: 0, left: 0, behavior: "instant" }));
      await page.evaluate(() => new Promise<void>(resolve => requestAnimationFrame(() => resolve())));
      await page.screenshot({ path: testInfo.outputPath("canceled-billing.png"), fullPage: true });
      await resume.click();
      await expect(page.getByText(proPrice(t.monthlyPrice), { exact: true })).toBeVisible();
      await expect(page.getByText(t.overageNotice)).toBeVisible();
      await expect(page.getByText(t.merchant)).toBeVisible();
      await expect(page.getByRole("link", { name: t.refundPolicy })).toHaveAttribute("href", new RegExp(`/${locale}/legal/refund$`));
      await expect(page.getByText(t.registrationNotice, { exact: true })).toBeVisible();
      await expect(page.getByRole("main").getByRole("status")).toHaveText(t.disabled);
      await expectScreen(page, page.getByRole("heading", { name: t.upgradePro, exact: true }));
      await page.screenshot({ path: testInfo.outputPath("checkout.png"), fullPage: true });
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
      const { customerKey } = await billingPost(page, "customer-key");
      let confirmations = 0;
      page.on("request", request => { if (request.method() === "POST" && request.url().endsWith("/billing/confirm")) confirmations++; });
      await page.goto(`/${locale}/billing/checkout/success?org=${orgId.toUpperCase()}&authKey=synthetic-auth-key&customerKey=${customerKey}`);
      await expect(page.getByRole("heading", { name: t.confirmResumeTitle, exact: true })).toBeVisible();
      await expect(page.getByText("₩0", { exact: true })).toBeVisible();
      await expect(page.getByText(t.confirmPeriod, { exact: true }).locator("..")).toContainText("2026-12-01 00:00 UTC");
      await expect(page.getByText(t.resumeUsageSettlement, { exact: true })).toBeVisible();
      expect(confirmations).toBe(0);
      expect(new URL(page.url()).searchParams.has("authKey")).toBe(false);
      expect(new URL(page.url()).searchParams.has("customerKey")).toBe(false);
      await page.screenshot({ path: testInfo.outputPath("resume-review.png"), fullPage: true });
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
      const main = page.getByRole("main");
      await expectScreen(page, title);
      await page.getByRole("button", { name: t.confirmResumeAction, exact: true }).click();
      await expect(main.getByRole("status")).toHaveText(t.resumed);
      await expectScreen(page, title);

      // The resumed fixture subscription is active, so the next registration is a paid start.
      await page.goto(`/${locale}/billing/checkout/success?org=${orgId}&authKey=synthetic-auth-key&customerKey=${customerKey}`);
      await expect(page.getByRole("heading", { name: t.confirmStartTitle, exact: true })).toBeVisible();
      await expect(page.getByText(t.confirmBaseAmount.replace("{amount}", "₩9,900"), { exact: true })).toBeVisible();
      await expectScreen(page, title);
      expect(confirmations).toBe(1);
      await page.getByRole("button", { name: t.confirmStartAction, exact: true }).click();
      await expect(main.getByRole("status")).toHaveText(t.authorized);
      await expectScreen(page, title);
      expect(confirmations).toBe(2);

      // A return without provider credentials fails without sending a confirmation.
      await page.goto(`/${locale}/billing/checkout/success?org=${orgId}`);
      await expect(main.getByRole("alert")).toHaveText(t.failed);
      await expectScreen(page, title);
      await page.goto(`/${locale}/billing/checkout/fail`);
      await expect(main.getByRole("alert")).toHaveText(t.failed);
      await expect(main.getByRole("link", { name: t.title, exact: true })).toHaveAttribute("href", `/${locale}/billing`);
      await expectScreen(page, main.getByRole("alert"));
      await expectScreen(page, title);
      expect(confirmations).toBe(2);
    });
  }
}

for (const { locale, theme, width, height } of screenCases) {
  for (const pending of [false, true]) {
    test(`${locale} invoice explicit confirmation ${theme} ${width}x${height} ${pending ? "pending" : "settled"}: callback privacy and read-only restoration`, async ({ page }, testInfo) => {
      const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).billing;
      await useScreen(page, { theme, width, height });
      await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-billing-invoice-${locale}-${theme}-${width}-${testInfo.retry}-${pending ? "pending" : "settled"}`, domain: "127.0.0.1", path: "/" }]);
      await page.route("https://js.tosspayments.com/**", route => route.abort());
      await page.goto(`/${locale}/billing?org=${orgId}`);
      const invoiceLink = page.getByRole("link", { name: t.confirmInvoiceAction, exact: true });
      const invoiceID = new URL((await invoiceLink.getAttribute("href"))!, page.url()).searchParams.get("invoice")!;
      await invoiceLink.click();
      await expect(page.getByText(t.invoiceRegistrationNotice, { exact: true })).toBeVisible();
      await expect(page.getByText("₩100", { exact: true })).toBeVisible();
      const { customerKey } = await billingPost(page, "customer-key");
      let preparations = 0, confirmations = 0;
      page.on("request", request => {
        if (request.method() !== "POST") return;
        if (request.url().endsWith(`/invoices/${invoiceID}/prepare`)) preparations++;
        if (request.url().endsWith("/billing/confirm")) confirmations++;
      });
      // Synthetic SDK return exercises our callback; provider registration is tested separately.
      await page.goto(`/${locale}/billing/checkout/success?org=${orgId}&invoice=${invoiceID}&authKey=synthetic-auth-key&customerKey=${customerKey}`);
      await expect(page.getByRole("heading", { name: t.confirmInvoiceTitle, exact: true })).toBeVisible();
      await expect(page.getByText(`2026-10 · ${t.invoiceRevision} 1`, { exact: true })).toBeVisible();
      await expect(page.getByText(t.confirmInvoiceNotice, { exact: true })).toBeVisible();
      await expect(page.getByText(t.invoiceUsageRecords, { exact: true })).toBeVisible();
      await expectVariant(page, locale, theme);
      await expectScreen(page, page.getByRole("heading", { name: t.confirmInvoiceTitle, exact: true }));
      expect(new URL(page.url()).searchParams.has("authKey")).toBe(false);
      expect(new URL(page.url()).searchParams.has("customerKey")).toBe(false);
      expect(preparations).toBe(1); expect(confirmations).toBe(0);
      const reviewURL = page.url();
      await page.reload();
      await expect(page.getByRole("button", { name: t.confirmInvoiceAction, exact: true })).toBeVisible();
      expect(preparations).toBe(1); expect(confirmations).toBe(0);
      await page.getByRole("button", { name: t.confirmInvoiceAction, exact: true }).click();
      await expect(page.getByRole("status")).toContainText(pending ? t.confirmationUnknown : t.invoiceSettled);
      expect(confirmations).toBe(1);
      await page.goto(reviewURL);
      await expect(page.getByRole("status")).toContainText(pending ? t.confirmationUnknown : t.invoiceSettled);
      expect(preparations).toBe(1); expect(confirmations).toBe(1);
      await expectScreen(page, page.getByRole("heading", { name: t.title, exact: true }));
      await page.screenshot({ path: testInfo.outputPath("invoice-result.png"), fullPage: true });
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
      await page.goto(`/${locale}/billing?org=${orgId}`);
      await expect(page.getByRole("link", { name: t.confirmInvoiceAction, exact: true })).toHaveCount(0);
      const section = page.getByRole("region", { name: t.invoices, exact: true });
      await expect(section).toContainText(pending ? t.invoiceSettlementModes.processing : t.invoiceStatuses.paid);
      // A guessed invoice in another organization is never a readable lookup or charge target.
      const other = await page.request.get(`/api/orgs/00000000-0000-0000-0000-0000000000a2/billing/invoices/${invoiceID}`);
      expect(other.status()).toBe(404);
      if (pending) {
        await page.getByRole("button", { name: t.cancel, exact: true }).click();
        await page.getByRole("button", { name: t.confirmCancel, exact: true }).click();
        await page.getByRole("link", { name: t.confirmResumeAction, exact: true }).click();
        const registration = await billingPost(page, "customer-key");
        await page.goto(`/${locale}/billing/checkout/success?org=${orgId}&authKey=synthetic-auth-key&customerKey=${registration.customerKey}`);
        await expect(page.getByRole("heading", { name: t.confirmResumeTitle, exact: true })).toBeVisible();
        await expect(page.getByText("₩0", { exact: true })).toBeVisible();
        await expect(page.getByText(t.resumeUsageSettlement, { exact: true })).toBeVisible();
        expect(confirmations).toBe(1);
        await page.getByRole("button", { name: t.confirmResumeAction, exact: true }).click();
        await expect(page.getByRole("status")).toContainText(t.resumed);
        expect(confirmations).toBe(2);
        await page.goto(`/${locale}/billing?org=${orgId}`);
        await expect(page.getByRole("region", { name: t.invoices, exact: true })).toContainText(t.invoiceSettlementModes.processing);
        const invoice = await page.request.get(`/api/orgs/${orgId}/billing/invoices/${invoiceID}`);
        expect(await invoice.json()).toMatchObject({ collectedWon: 0, balanceWon: 100, reconciling: true });
        expect(preparations).toBe(1); expect(confirmations).toBe(2);
      }
    });
  }
}

for (const { locale, theme, width, height } of screenCases) {
  test(`${locale} card registration with a provider key ${theme} ${width}x${height}: agreement, SDK failure and provider handoff`, async ({ page, baseURL }, testInfo) => {
    const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).billing;
    const clientKey = "test_ck_synthetic_e2e_not_a_real_key";
    const errors: string[] = [], external: string[] = [];
    page.on("pageerror", error => errors.push(error.message));
    page.on("request", request => { if (/^https?:/.test(request.url()) && new URL(request.url()).origin !== baseURL) external.push(request.url()); });
    await useScreen(page, { theme, width, height });
    await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-billing-key-${locale}-${theme}-${width}-${testInfo.retry}`, domain: "127.0.0.1", path: "/" }]);
    // The E2E build has no provider key, so only the browser bundle receives a synthetic one.
    let injected = 0;
    await page.route("**/_next/static/**/*.js", async route => {
      const response = await route.fetch();
      const body = (await response.text()).replace(/[\w$]+(?:\.default)?\.env\.NEXT_PUBLIC_TOSS_CLIENT_KEY/g, () => { injected++; return JSON.stringify(clientKey); });
      await route.fulfill({ response, body });
    });
    let sdkAvailable = false;
    await page.route(/^https:\/\/([^/]+\.)?tosspayments\.com\//, route => sdkAvailable
      ? route.fulfill({ contentType: "text/javascript", body: `window.TossPayments = key => ({ payment: ({ customerKey }) => ({
          requestBillingAuth: options => { window.syntheticBillingAuth = { key, customerKey, ...options }; return new Promise(() => {}); } }) });` })
      : route.abort());
    await billingPost(page, "cancel");
    const main = page.getByRole("main");
    const register = main.getByRole("button", { name: t.startCheckout, exact: true });
    const billingPath = `/${locale}/billing?org=${orgId}`;

    // Checkout opens by client navigation: a server render of this build would not know the key.
    await page.goto(billingPath);
    await main.getByRole("link", { name: t.confirmInvoiceAction, exact: true }).click();
    await expect(main.getByRole("heading", { name: t.confirmInvoiceTitle, exact: true })).toBeVisible();
    await expect(main.getByText("₩100", { exact: true })).toBeVisible();
    await expect(main.getByText(t.disabled, { exact: true })).toHaveCount(0);
    expect(injected).toBeGreaterThan(0);
    await expect(register).toBeDisabled();
    await main.getByRole("checkbox", { name: t.invoiceAgree, exact: true }).check();
    await expect(register).toBeEnabled();
    await expectVariant(page, locale, theme);
    await expectScreen(page, main.getByRole("heading", { name: t.confirmInvoiceTitle, exact: true }));
    await page.screenshot({ path: testInfo.outputPath("key-invoice.png"), fullPage: true });

    await page.goto(billingPath);
    await main.getByRole("link", { name: t.confirmResumeAction, exact: true }).click();
    const heading = main.getByRole("heading", { name: t.upgradePro, exact: true });
    await expect(main.getByText(proPrice(t.monthlyPrice), { exact: true })).toBeVisible();
    await expect(main.getByText(t.disabled, { exact: true })).toHaveCount(0);
    await expect(register).toBeDisabled();
    await main.getByRole("checkbox", { name: t.agree, exact: true }).check();
    await expect(register).toBeEnabled();
    await expectScreen(page, heading);
    await page.screenshot({ path: testInfo.outputPath("key-ready.png"), fullPage: true });
    expect(external).toEqual([]);

    await register.click();
    await expect(main.getByRole("alert")).toHaveText(t.failed);
    await expect(register).toBeEnabled();
    await expectScreen(page, heading);
    await page.evaluate(() => window.scrollTo({ top: 0, left: 0, behavior: "instant" }));
    await page.screenshot({ path: testInfo.outputPath("key-failed.png"), fullPage: true });

    sdkAvailable = true;
    await register.click();
    const { customerKey } = await billingPost(page, "customer-key");
    const checkout = `${baseURL}/${locale}/billing/checkout`;
    await expect.poll(() => page.evaluate(() => (window as unknown as { syntheticBillingAuth?: unknown }).syntheticBillingAuth)).toEqual({
      key: clientKey, customerKey, method: "CARD", successUrl: `${checkout}/success?org=${orgId}`, failUrl: `${checkout}/fail`,
    });
    await expect(main.getByRole("alert")).toHaveCount(0);
    await expect(register).toBeDisabled();
    await expectScreen(page, heading);
    // One failed and one successful SDK load; nothing else leaves the test host.
    expect(external).toEqual(Array(2).fill("https://js.tosspayments.com/v2/standard"));
    expect(errors).toEqual([]);
    await page.unrouteAll({ behavior: "wait" });
  });
}
