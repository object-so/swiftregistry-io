import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { randomUUID } from "node:crypto";

const orgID = "00000000-0000-0000-0000-0000000000a1";
const teamID = "00000000-0000-0000-0000-0000000000e2";
const base = `/api/orgs/${orgID}/packages/acme/kit/grants`;

for (const locale of ["ko", "en", "ja"] as const) for (const theme of ["dark", "light"] as const) for (const width of [390, 768, 1280]) {
  test(`${locale} package access ${theme} ${width}`, async ({ page }, testInfo) => {
    const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).dash.packageManagement.access;
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.context().addCookies([{ name: "swr_session", value: `e2e-packages-signing-grants-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
    await page.goto(`/${locale}/dashboard/packages/acme/kit?org=${orgID}`);
    const section = page.getByRole("region", { name: t.title, exact: true });
    await expect(section.getByText(t.empty, { exact: true })).toBeVisible();
    await expect(section.getByRole("button", { name: t.save, exact: true })).toBeDisabled();
    const subject = section.getByRole("combobox", { name: t.subject, exact: true });
    await subject.click();
    await expect(page.getByRole("option", { name: `Suspended CI · ${t.serviceAccount}`, exact: true })).toBeDisabled();
    await page.getByRole("option", { name: `Release engineers · ${t.team}`, exact: true }).click();
    const permission = section.getByRole("combobox", { name: t.permission, exact: true });
    await permission.click(); await page.keyboard.press("ArrowDown"); await page.keyboard.press("Enter");
    await expect(permission).toHaveText(t.publish); await expect(permission).toBeFocused();
    await expect(page.getByRole("option")).toHaveCount(0);
    for (const control of [subject, permission]) expect(await control.evaluate(element => element.getBoundingClientRect().height)).toBeGreaterThanOrEqual(44);
    await expect(page.locator("select:visible")).toHaveCount(0);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1)).toBe(true);
    await page.screenshot({ path: testInfo.outputPath("package-grant-selected.png"), fullPage: true });
    const saved = page.waitForResponse(response => response.request().method() === "PUT" && new URL(response.url()).pathname === base + "/team/" + teamID);
    await section.getByRole("button", { name: t.save, exact: true }).click();
    const response = await saved;
    expect(response.status()).toBe(200);
    expect(response.request().postDataJSON()).toEqual({ permission: "publish" });
    expect(await response.request().headerValue("x-csrf-token")).toMatch(/^[A-Za-z0-9_-]{32,64}\.[a-f0-9]{64}$/);
    const row = section.locator(".sr-card").filter({ has: page.getByText("Release engineers", { exact: true }) });
    await expect(row).toBeVisible();
    await expect(section.getByRole("heading", { name: t.title, exact: true })).toBeFocused();
    const focusBounds = await section.getByRole("heading", { name: t.title, exact: true }).evaluate(element => {
      const rect = element.getBoundingClientRect();
      const covering = Array.from(document.querySelectorAll(".sticky.top-0")).map(header => header.getBoundingClientRect())
        .filter(header => header.width > 0 && header.top <= 0 && header.bottom > 0 && header.left <= rect.left && header.right > rect.left);
      return { top: rect.top, coverBottom: Math.max(0, ...covering.map(header => header.bottom)) };
    });
    expect(focusBounds.top).toBeGreaterThanOrEqual(focusBounds.coverBottom);
    const card = await row.evaluate(element => ({ padding: getComputedStyle(element).paddingTop, radius: getComputedStyle(element).borderRadius }));
    expect(card.padding).toBe(width < 768 ? "16px" : "24px");
    expect(card.radius).toBe("14px");
    await page.screenshot({ path: testInfo.outputPath("package-grant-saved.png"), fullPage: true });
    let deletes = 0;
    page.on("request", request => { if (request.method() === "DELETE" && new URL(request.url()).pathname === base + "/team/" + teamID) deletes++; });
    const revoke = row.getByRole("button", { name: t.revoke, exact: true });
    await revoke.click();
    const confirmation = row.getByRole("alertdialog");
    await expect(confirmation).toContainText("Release engineers"); await expect(confirmation).toContainText("acme.kit");
    await expect(confirmation.getByRole("button", { name: t.cancel, exact: true })).toBeFocused();
    expect(deletes).toBe(0);
    await page.screenshot({ path: testInfo.outputPath("package-grant-confirmation.png"), fullPage: true });
    await page.keyboard.press("Escape"); await expect(row.getByRole("alertdialog")).toHaveCount(0); await expect(revoke).toBeFocused();
    await revoke.click(); await confirmation.getByRole("button", { name: t.confirm, exact: true }).click();
    await expect(section.getByText(t.empty, { exact: true })).toBeVisible(); expect(deletes).toBe(1);
    await expect(section.getByRole("heading", { name: t.title, exact: true })).toBeFocused();
  });
}

test("package access loss hides private details after a rejected mutation", async ({ page }) => {
  await page.context().addCookies([{ name: "swr_session", value: `e2e-packages-signing-grants-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
  await page.goto(`/en/dashboard/packages/acme/kit?org=${orgID}`);
  const section = page.getByRole("region", { name: "Package access", exact: true });
  await expect(section.getByText("No direct grants.", { exact: true })).toBeVisible();
  await section.getByRole("combobox", { name: "Member, team or service account", exact: true }).click();
  await page.getByRole("option", { name: "Release engineers · Team", exact: true }).click();
  await page.route("**" + base + "/team/" + teamID, route => route.fulfill({ status: 401, json: { status: 401 } }));
  await section.getByRole("button", { name: "Save grant", exact: true }).click();
  await expect(page.getByRole("heading", { name: "acme.kit", exact: true })).toHaveCount(0);
  await expect(section).toHaveCount(0);
  await expect(page.getByRole("main").getByRole("alert")).toHaveText("Package access is no longer available. Reload to check your access.");
});
