import { test, expect } from "@playwright/test";
import { inventory } from "./release-signature-fixture.mjs";
import { expectScreen, expectVariant, messages, screenCases, useScreen } from "./screen";

for (const { locale, theme, width, height } of screenCases) {
  const t = messages(locale);
  test(`${locale} ${theme} ${width}: signed and unsigned release detail`, async ({ page }, info) => {
    await useScreen(page, { theme, width, height });
    await page.context().addCookies([{ name: "swr_session", value: "e2e-packages-signing-foundation-575-detail", domain: "127.0.0.1", path: "/" }]);
    await page.goto(`/${locale}/dashboard/signing/releases/00000000-0000-0000-0000-0000000000a1/acme/kit?version=1.0.0`);
    await expect(page.getByRole("heading", { name: t.signingUI.publisherSignature, exact: true })).toBeVisible();
    await expect(page.getByText("Acme iOS signing fixture", { exact: true })).toBeVisible();
    await expect(page.getByText("b".repeat(64), { exact: true })).toBeVisible();
    await expect(page.getByText(t.signingUI.unavailable, { exact: true })).toBeVisible();
    await expect(page.getByText(t.signingUI.releasePublishCredential.trustedPublisher, { exact: true })).toBeVisible();
    await expect(page.getByText(t.signingUI.releasePolicyDecision.warn, { exact: true })).toBeVisible();
    await expect(page.getByText(t.signingUI.releaseOSVCoverageStatus.complete, { exact: true })).toBeVisible();
    await expect(page.getByText(inventory.entries[0].provenance.builderID, { exact: true })).toBeVisible();
    await expect(page.getByRole("link", { name: t.signingUI.downloadSBOM, exact: true })).toHaveAttribute("href", /\/provenance\/d{64}\/sbom$/);
    await expectVariant(page, locale, theme);
    await expectScreen(page, page.getByRole("heading", { name: t.signingUI.release, exact: true }));
    await page.screenshot({ path: info.outputPath("signed-detail.png"), fullPage: true });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    await page.context().addCookies([{ name: "swr_session", value: "e2e-packages-signing-foundation-575-unsigned", domain: "127.0.0.1", path: "/" }]);
    await page.reload();
    await expect(page.getByText(t.signingUI.absent, { exact: true })).toBeVisible();
    await expect(page.getByText("Acme iOS signing fixture", { exact: true })).toHaveCount(0);
    await page.screenshot({ path: info.outputPath("unsigned-detail.png"), fullPage: true });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
  });
}
