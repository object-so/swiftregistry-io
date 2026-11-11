import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { randomUUID } from "node:crypto";

const organizationID = "00000000-0000-0000-0000-0000000000a1";
const packageID = "00000000-0000-0000-0000-0000000000d1";

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    for (const width of [390, 768, 1280]) {
      test(`${locale} package-scoped tokens ${theme} ${width}`, async ({ page }, testInfo) => {
        const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
        await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
        await page.addInitScript(value => localStorage.setItem("theme", value), theme);
        await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-tokens-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
        await page.goto(`/${locale}/tokens?org=${organizationID}`);
        await expect(page.getByRole("heading", { level: 1 })).toHaveText(t.tokens.title);
        const checkbox = page.getByRole("checkbox", { name: "acme.kit", exact: true });
        await expect(checkbox).toBeVisible();
        const create = page.getByRole("button", { name: t.tokens.create, exact: true });
        const name = "CI " + "release-".repeat(9) + "kit";
        await page.getByRole("textbox", { name: t.tokens.nameLabel, exact: true }).fill(name);
        await expect(create).toBeDisabled();
        await checkbox.check();
        const permission = page.getByRole("combobox", { name: `${t.tokens.packageAccess}: acme.kit`, exact: true });
        await permission.click();
        await page.keyboard.press("ArrowDown");
        await page.keyboard.press("Enter");
        await expect(permission).toHaveText(t.tokens.publish);
        await expect(permission).toBeFocused();
        await expect(checkbox).toBeChecked();
        await expect(page.getByRole("option")).toHaveCount(0);
        expect(await checkbox.locator("..").evaluate(element => element.getBoundingClientRect().height)).toBeGreaterThanOrEqual(44);
        expect(await permission.evaluate(element => element.getBoundingClientRect().height)).toBeGreaterThanOrEqual(44);
        await expect(page.locator("select:visible")).toHaveCount(0);
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1)).toBe(true);
        await page.screenshot({ path: testInfo.outputPath("tokens-selected.png"), fullPage: true });

        const issued = page.waitForResponse(response => response.request().method() === "POST" &&
          new URL(response.url()).pathname === `/api/orgs/${organizationID}/tokens`);
        await create.click();
        const response = await issued;
        expect(response.status()).toBe(201);
        expect(response.request().postDataJSON()).toEqual({
          name, scopes: ["package:read", "package:publish"], packages: [{ packageID, permission: "publish" }],
        });
        const credential = await response.json();
        await expect(page.getByText(credential.token, { exact: true })).toBeVisible();
        try {
          await expect(page.getByText(credential.token, { exact: true })).toBeInViewport();
        } catch (error) {
          const geometry = await page.getByText(credential.token, { exact: true }).evaluate(element => {
            const active = document.activeElement;
            return { key: element.getBoundingClientRect().toJSON(), scrollY, viewport: { width: innerWidth, height: innerHeight },
              active: active ? { tag: active.tagName, id: active.id, text: active.textContent?.slice(0, 32),
                rect: active.getBoundingClientRect().toJSON() } : null,
              copy: Array.from(document.querySelectorAll("button")).filter(button => button.textContent?.trim() === "복사")
                .map(button => ({ rect: button.getBoundingClientRect().toJSON(), focused: button === active })) };
          });
          await testInfo.attach("key-viewport-geometry", { body: JSON.stringify(geometry), contentType: "application/json" });
          throw error;
        }
        await page.screenshot({ path: testInfo.outputPath("tokens-issued.png"), fullPage: true });
        await page.getByRole("button", { name: t.tokens.close, exact: true }).click();
        await expect(page.getByText(credential.token, { exact: true })).toHaveCount(0);
        const metadata = await page.request.get(`/api/orgs/${organizationID}/tokens`);
        expect(metadata.status()).toBe(200);
        expect(await metadata.text()).not.toContain(credential.token);

        let deletes = 0;
        page.on("request", request => { if (request.method() === "DELETE" && new URL(request.url()).pathname.endsWith("/" + credential.id)) deletes++; });
        const revoke = page.getByRole("button", { name: `${t.tokens.revoke}: ${name}`, exact: true });
        await revoke.click();
        await expect(page.getByRole("dialog", { name: t.tokens.revoke, exact: true })).toBeVisible();
        await page.screenshot({ path: testInfo.outputPath("tokens-revoke-confirmation.png"), fullPage: true });
        expect(deletes).toBe(0);
        await page.keyboard.press("Escape");
        await expect(page.getByRole("dialog")).toHaveCount(0);
        await expect(revoke).toBeFocused();
        await revoke.click();
        await page.getByRole("dialog").getByRole("button", { name: t.tokens.revoke, exact: true }).click();
        await expect(page.getByRole("region", { name: t.tokens.issued, exact: true }).getByText(t.tokens.revoked, { exact: true })).toBeVisible();
        await expect(page.getByRole("heading", { name: t.tokens.issued, exact: true })).toBeFocused();
        expect(deletes).toBe(1);
      });
    }
  }
}

test("finishing token issuance preserves focus moved outside the form", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-tokens-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
  await page.goto(`/en/tokens?org=${organizationID}`);
  await page.getByRole("textbox", { name: "Token name", exact: true }).fill("Focus continuity");
  await page.getByRole("checkbox", { name: "acme.kit", exact: true }).check();
  let release!: () => void;
  const pending = new Promise<void>(resolve => { release = resolve; });
  await page.route(`**/api/orgs/${organizationID}/tokens`, async route => {
    if (route.request().method() !== "POST") return route.continue();
    await pending;
    await route.fulfill({ status: 201, json: { id: randomUUID(), name: "Focus continuity",
      token: "swr_focus_fixture_not_a_real_key", scopes: ["package:read"], packages: [{ packageID, permission: "read" }] } });
  });
  const requested = page.waitForRequest(request => request.method() === "POST" && new URL(request.url()).pathname.endsWith("/tokens"));
  await page.getByRole("button", { name: "Create token", exact: true }).click();
  await requested;
  const outside = page.getByRole("link", { name: "Account settings", exact: true });
  try {
    await outside.focus();
    release();
    await expect(page.getByText("swr_focus_fixture_not_a_real_key", { exact: true })).toBeVisible();
    await expect(outside).toBeFocused();
  } finally { release(); }
});
