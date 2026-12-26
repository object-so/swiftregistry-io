import { test, expect } from "@playwright/test";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    test(`${locale} packages and signing ${theme}`, async ({ page }, testInfo) => {
      const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
      const pkg = t.dash.packageManagement;
      await page.setViewportSize(theme === "dark" ? { width: 1280, height: 900 } : { width: 390, height: 844 });
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      await page.context().addCookies([{ name: "swr_session", value: `e2e-packages-signing-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
      await page.goto(`/${locale}/dashboard/packages`);
      await expect(page.getByRole("link", { name: "acme.kit", exact: true })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("dashPackages.png"), fullPage: true });
      await page.getByRole("link", { name: "acme.kit", exact: true }).click();
      await expect(page.getByRole("heading", { name: "acme.kit", exact: true })).toBeVisible();
      await expect(page.getByRole("link", { name: "1.0.0", exact: true })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("pkgManage.png"), fullPage: true });
      await page.getByRole("button", { name: pkg.changeVisibility, exact: true }).click();
      const visibilityDialog = page.getByRole("dialog", { name: pkg.changeVisibility });
      await expect.poll(() => visibilityDialog.evaluate(node => { const box = node.getBoundingClientRect(); return Math.abs(box.left + box.right - document.documentElement.clientWidth); })).toBeLessThanOrEqual(2);
      await expect(visibilityDialog).toBeVisible();
      const confirm = visibilityDialog.getByRole("button", { name: pkg.confirm, exact: true });
      await visibilityDialog.getByLabel(pkg.confirmName).fill("acme.wrong");
      await expect(confirm).toBeDisabled();
      await visibilityDialog.getByLabel(pkg.confirmName).fill("acme.kit");
      await expect(confirm).toBeEnabled();
      await page.screenshot({ path: testInfo.outputPath("visibility-confirm.png"), fullPage: true });
      const update = page.waitForResponse(response => response.url().endsWith("/visibility") && response.request().method() === "PATCH");
      await confirm.click();
      expect((await update).status()).toBe(200);
      await expect(visibilityDialog).toHaveCount(0);
      await page.reload();
      await expect(page.getByText(pkg.private, { exact: true })).toBeVisible();
      await page.goto(`/${locale}/dashboard/signing/certificates`);
      await expect(page.getByRole("heading", { name: "acme package signing", exact: true })).toBeVisible();
      await page.getByLabel(t.signingUI.csrFile).setInputFiles({ name: "signing.csr", mimeType: "application/pkcs10", buffer: Buffer.from("-----BEGIN CERTIFICATE REQUEST-----\nfixture-csr\n-----END CERTIFICATE REQUEST-----") });
      await page.getByRole("button", { name: t.signingUI.csrSubmit, exact: true }).click();
      await expect(page.getByRole("status")).toHaveText(t.signingUI.csrPending);
      await expect(page.getByText(t.signingUI.requestStates.pending, { exact: true })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("certificates.png"), fullPage: true });
      await page.getByRole("button", { name: t.signingUI.approveCA, exact: true }).click();
      await expect(page.getByRole("status")).toHaveText(t.signingUI.caApproved);
      // Compare the rendered certificate to the authenticated GET independently.
      // The browser no longer makes a second GET after the server renders it.
      const certificateLink = page.getByRole("link", { name: "acme package signing", exact: true });
      const href = new URL((await certificateLink.getAttribute("href"))!, page.url());
      const id = href.pathname.split("/").at(-1);
      const org = href.searchParams.get("org");
      expect(id).toBe("ca-cert");
      expect(org).toBe("00000000-0000-0000-0000-0000000000a1");
      const apiPath = `/api/orgs/${org}/signing/certificates/${id}`;
      const certificateResponse = await page.request.get(apiPath);
      expect(certificateResponse.status()).toBe(200);
      const detail = await certificateResponse.json();
      const clientReads: string[] = [];
      page.on("request", request => {
        if (request.method() === "GET" && new URL(request.url()).pathname === apiPath) clientReads.push(apiPath);
      });
      await certificateLink.click();
      expect(typeof detail.subject).toBe("string");
      expect(detail.subject.trim()).not.toBe("");
      await expect(page.getByRole("heading", { level: 1 })).toHaveCount(1);
      await expect(page.getByRole("heading", { level: 1 })).toHaveText(detail.subject);
      await expect(page.getByText("01020304", { exact: true })).toBeVisible();
      await page.screenshot({ path: testInfo.outputPath("certDetail.png"), fullPage: true });
      await page.getByRole("tab", { name: t.signingUI.chain, exact: true }).click();
      await expect(page.getByRole("tabpanel")).toContainText("Registry CA");
      expect(clientReads).toEqual([]);
      await page.getByRole("tab", { name: t.signingUI.signedReleases, exact: true }).click();
      await expect(page.getByRole("link", { name: "acme.kit 1.0.0", exact: true })).toBeVisible();
      await page.getByRole("button", { name: t.signingUI.revokeCertificate, exact: true }).click();
      const revokeDialog = page.getByRole("dialog", { name: t.signingUI.revokeConfirm });
      await expect.poll(() => revokeDialog.evaluate(node => { const box = node.getBoundingClientRect(); return Math.abs(box.left + box.right - document.documentElement.clientWidth); })).toBeLessThanOrEqual(2);
      await expect(revokeDialog).toBeVisible();
      await revokeDialog.getByLabel(t.signingUI.revokeReason).fill("key compromise");
      await page.screenshot({ path: testInfo.outputPath("revoke-confirm.png"), fullPage: true });
      await revokeDialog.getByRole("button", { name: t.signingUI.revokeCertificate, exact: true }).click();
      await expect(revokeDialog).toHaveCount(0);
      await expect(page.getByRole("button", { name: t.signingUI.revokeCertificate, exact: true })).toBeDisabled();
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
    });
  }
}
