import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import type { Dictionary } from "../lib/i18n";
import type { components } from "../lib/api/management";

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 1280]) {
  const t: Dictionary = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
  test(`${locale} ${theme} ${width}: signed and unsigned release detail`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.context().addCookies([{ name: "swr_session", value: "e2e-packages-signing-foundation-575-detail", domain: "127.0.0.1", path: "/" }]);
    const data: components["schemas"]["ReleaseSignature"] = {
      publisherSignature: { present: true, format: "cms-1.0.0", signerSubject: "Acme iOS signing fixture", signerFingerprint: "b".repeat(64), signerPublicKeyFingerprint: "c".repeat(64) },
      registryAttestation: { present: false, format: null },
    };
    await page.route("**/api/orgs/00000000-0000-0000-0000-0000000000a1/packages/acme/kit/releases/1.0.0/signature", route => route.fulfill({ json: data }));
    await page.goto(`/${locale}/dashboard/signing/releases/00000000-0000-0000-0000-0000000000a1/acme/kit?version=1.0.0`);
    await expect(page.getByRole("heading", { name: t.signingUI.publisherSignature, exact: true })).toBeVisible();
    await expect(page.getByText("Acme iOS signing fixture", { exact: true })).toBeVisible();
    await expect(page.getByText("b".repeat(64), { exact: true })).toBeVisible();
    await expect(page.getByText(t.signingUI.unavailable, { exact: true })).toBeVisible();
    await page.screenshot({ path: info.outputPath("signed-detail.png"), fullPage: true });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    data.publisherSignature = { present: false, format: null };
    await page.reload();
    await expect(page.getByText(t.signingUI.absent, { exact: true })).toBeVisible();
    await expect(page.getByText("Acme iOS signing fixture", { exact: true })).toHaveCount(0);
    await page.screenshot({ path: info.outputPath("unsigned-detail.png"), fullPage: true });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
  });
}
