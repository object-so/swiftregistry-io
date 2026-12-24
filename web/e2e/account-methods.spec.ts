import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { randomUUID } from "node:crypto";
import type { components } from "../lib/api/management";
import { expectScreen, expectVariant, messages, screenCases, useScreen } from "./screen";

// UI fixtures only: the proof below is a routed response, and no credential change is ever granted.
for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    for (const width of [390, 1280]) {
      test(`${locale} account proof failures ${theme} ${width}`, async ({ page }, testInfo) => {
        const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
        const account = `/${locale}/account`, secret = "synthetic-current-password";
        await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
        await page.addInitScript(value => localStorage.setItem("theme", value), theme);
        await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
        const mutations: string[] = [], proofChecks: string[] = [];
        page.on("request", request => {
          const path = new URL(request.url()).pathname;
          if ((path === "/api/account" || path.startsWith("/api/account/")) && !path.startsWith("/api/account/reauth/") && request.method() !== "GET") mutations.push(path);
        });
        let denial = 401;
        await page.route("**/api/account/reauth/password", async route => {
          const request = route.request(), body = request.postDataJSON();
          expect(request.method()).toBe("POST");
          expect(body.intent.kind).toBe("setPassword");
          expect(body.currentPassword).toBe(secret);
          expect(request.headers()["x-account-user-id"]).toBe("00000000-0000-0000-0000-000000000001");
          expect(request.url()).not.toContain(secret);
          proofChecks.push(body.intent.id);
          await route.fulfill({ status: denial, json: { status: denial } });
        });
        await page.goto(account);
        await expect(page.locator("html")).toHaveAttribute("data-theme", theme);
        const methods = page.locator("[data-account-methods]");
        const change = methods.getByRole("button", { name: t.account.changePassword, exact: true });
        for (const [status, message] of [[401, t.accountMethods.sessionExpired], [403, t.accountMethods.error]] as const) {
          denial = status;
          await change.click();
          const dialog = page.getByRole("dialog", { name: t.account.changePassword, exact: true });
          await dialog.getByRole("button", { name: t.accountMethods.verifyPassword, exact: true }).click();
          await expect(dialog.getByLabel(t.account.currentPassword, { exact: true })).toHaveValue("");
          await dialog.getByLabel(t.account.currentPassword, { exact: true }).fill(secret);
          await dialog.getByRole("button", { name: t.accountMethods.verify, exact: true }).click();
          await expect(dialog.getByRole("alert")).toHaveText(message);
          await expect(page.getByLabel(t.account.newPassword, { exact: true })).toHaveCount(0);
          await dialog.getByRole("alert").scrollIntoViewIfNeeded();
          await page.screenshot({ path: testInfo.outputPath(`proof-${status}.png`) });
          await dialog.press("Escape");
          await expect(page.getByRole("dialog")).toHaveCount(0);
          await expect(change).toBeFocused();
        }
        expect(proofChecks).toHaveLength(2);
        expect(new Set(proofChecks).size).toBe(2);

        // A direct callback URL without a matching per-browser intent cannot resume an action.
        await page.goto(`${account}?reauth=ready&intent=${randomUUID()}`);
        await expect(methods.getByRole("alert")).toHaveText(t.accountMethods.expired);
        await expect(page).toHaveURL(url => !url.searchParams.has("reauth") && !url.searchParams.has("intent"));
        await methods.getByRole("alert").scrollIntoViewIfNeeded();
        await page.screenshot({ path: testInfo.outputPath("missing-intent.png") });
        await page.reload();
        await expect(methods.getByRole("alert")).toHaveCount(0);
        await expect(page.getByRole("dialog")).toHaveCount(0);
        await page.goBack();
        await expect(methods).toBeVisible();
        await expect(page.getByRole("dialog")).toHaveCount(0);

        // Public intent metadata reproduces the error screen; it is not an authentication proof.
        const intentID = randomUUID();
        await page.evaluate(({ locale, intentID }) => sessionStorage.setItem("swr-account-intent", JSON.stringify({
          intent: { id: intentID, kind: "link", target: "github", locale },
          userID: "00000000-0000-0000-0000-000000000001", origin: location.origin, expiresAt: Date.now() + 60_000,
        })), { locale, intentID });
        await page.goto(`${account}?connection=conflict&intent=${intentID}`);
        await expect(methods.getByRole("alert")).toHaveText(t.accountMethods.conflict);
        await expect(page).toHaveURL(url => !url.searchParams.has("connection") && !url.searchParams.has("intent"));
        expect(await page.evaluate(() => sessionStorage.getItem("swr-account-intent"))).toBeNull();
        await methods.getByRole("alert").scrollIntoViewIfNeeded();
        await page.screenshot({ path: testInfo.outputPath("connection-conflict.png") });

        // A current-session denial clears the whole account view, including unrelated drafts.
        await page.getByLabel(t.account.name, { exact: true }).fill("Discard this profile draft");
        await page.getByLabel(`${t.account.totp}: ${t.account.currentPassword}`, { exact: true }).fill(secret);
        await page.route("**/api/account", async route => {
          expect(route.request().method()).toBe("GET");
          await route.fulfill({ status: 401, json: { status: 401 } });
        });
        await methods.getByRole("button", { name: t.accountMethods.refresh, exact: true }).click();
        await expect(page.getByText(t.accountMethods.accountUnavailable, { exact: true })).toBeVisible();
        await expect(page.locator("[data-account-settings]")).toHaveCount(0);
        await expect(page.locator("input[type=password]")).toHaveCount(0);
        await expect(page.getByLabel(t.account.name, { exact: true })).toHaveCount(0);
        await page.screenshot({ path: testInfo.outputPath("session-revoked.png") });
        expect(mutations).toEqual([]);
        expect(proofChecks).toHaveLength(2);
        expect(await page.evaluate(() => document.documentElement.scrollWidth > innerWidth)).toBe(false);
      });
    }
  }
}

for (const width of [390, 1280]) {
  test(`rejected displayed-account write clears stale fields ${width}`, async ({ page }, testInfo) => {
    const t = JSON.parse(readFileSync(new URL("../messages/en.json", import.meta.url), "utf8"));
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
    await page.goto("/en/account");
    const subjects: string[] = [];
    await page.route("**/api/account", async route => {
      expect(route.request().method()).toBe("PATCH");
      subjects.push(route.request().headers()["x-account-user-id"]);
      await route.fulfill({ status: 401, json: { status: 401 } });
    });
    await page.getByLabel(t.account.name, { exact: true }).fill("Old account draft");
    await page.getByLabel(`${t.account.totp}: ${t.account.currentPassword}`, { exact: true }).fill("old-account-secret");
    await page.getByRole("button", { name: t.account.save, exact: true }).click();
    await expect(page.getByText(t.accountMethods.accountUnavailable, { exact: true })).toBeVisible();
    expect(subjects).toEqual(["00000000-0000-0000-0000-000000000001"]);
    await expect(page.getByLabel(t.account.name, { exact: true })).toHaveCount(0);
    await expect(page.locator("input[type=password]")).toHaveCount(0);
    await page.screenshot({ path: testInfo.outputPath("subject-write-rejected.png") });
  });
}

const passkeys = [
  { id: "00000000-0000-4000-8000-0000000000f1", name: "Fixture laptop " + "long-name-".repeat(6), createdAt: "2026-11-01T00:00:00Z", reauthenticationAllowed: true },
  { id: "00000000-0000-4000-8000-0000000000f2", name: "Fixture phone", createdAt: "2026-11-01T00:00:00Z", reauthenticationAllowed: false },
];
const blockedPasskeys = passkeys.map(key => ({ ...key, reauthenticationAllowed: false }));
const connection = { id: "00000000-0000-4000-8000-0000000000f3", provider: "github", reauthenticationAllowed: true } as const;

for (const { locale, theme, width, height } of screenCases) {
  test(`mock sign-in method screens ${locale} ${theme} ${width}x${height}`, async ({ page }) => {
    const { account: c, accountMethods: t } = messages(locale);
    const methods = page.locator("[data-account-methods]");
    const heading = methods.getByRole("heading", { name: t.methodsTitle, exact: true });
    const button = (name: string) => methods.getByRole("button", { name, exact: true });
    let status: Partial<components["schemas"]["AccountStatus"]> = {};
    const removals: string[] = [];
    await useScreen(page, { theme, width, height });
    await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
    await page.route("**/api/account", async route => {
      expect(route.request().method()).toBe("GET");
      const response = await route.fetch();
      await route.fulfill({ response, json: { ...await response.json(), ...status } });
    });
    await page.route("**/api/account/reauth/password", route => route.fulfill({ json: {
      intentID: route.request().postDataJSON().intent.id, expiresAt: new Date(Date.now() + 60_000).toISOString(),
    } satisfies components["schemas"]["AccountActionReady"] }));
    await page.route("**/api/account/passkeys/*", route => {
      removals.push(`${route.request().method()} ${new URL(route.request().url()).pathname}`);
      return route.fulfill({ status: 409, json: { status: 409 } });
    });
    async function show(next: typeof status) {
      status = next;
      await button(t.refresh).click();
      await expect(methods.getByRole("status")).toHaveText(c.saved);
    }

    await page.goto(`/${locale}/account`);
    await expectVariant(page, locale, theme);
    await show({ availableProviders: ["github", "google"], connections: [connection], passkeys });
    await expect(methods.getByRole("listitem")).toHaveCount(2);
    for (const name of [c.changePassword, t.removePassword, t.addPasskey, t.disconnect, t.connect]) await expect(button(name)).toBeEnabled();
    await expectScreen(page, heading);

    const removal = page.getByRole("dialog", { name: passkeys[0].name });
    await button(c.remove).first().click();
    await expect(removal.getByText(t.verifyKept, { exact: true })).toBeVisible();
    await removal.getByRole("button", { name: t.verifyPassword, exact: true }).click();
    await removal.getByLabel(c.currentPassword, { exact: true }).fill("synthetic-current-password");
    await expectScreen(page, heading);
    await removal.getByRole("button", { name: t.verify, exact: true }).click();
    await expect(removal.getByText(t.confirmAction, { exact: true })).toBeVisible();
    await expectScreen(page, heading);
    expect(removals).toEqual([]);
    await removal.getByRole("button", { name: t.confirmRemove, exact: true }).click();
    await expect(methods.getByRole("alert")).toHaveText(t.lastMethod);
    await expect(removal.getByRole("button", { name: t.confirmRemove, exact: true })).toBeDisabled();
    await expectScreen(page, heading);
    expect(removals).toEqual([`DELETE /api/account/passkeys/${passkeys[0].id}`]);
    await removal.press("Escape");

    await show({ ssoEnforced: true, passwordReauthenticationAllowed: false, passkeys: blockedPasskeys,
      ssoConnections: [{ id: "00000000-0000-4000-8000-0000000000f4", organizationName: "Acme", reauthenticationAllowed: true }] });
    await expect(methods.getByText(t.ssoPolicy, { exact: true })).toBeVisible();
    await button(c.changePassword).click();
    await expect(page.getByRole("dialog").getByRole("button")).toHaveText([`${t.verifySSO} · Acme`, c.cancel]);
    await expectScreen(page, heading);
    await page.getByRole("dialog").press("Escape");

    await show({ ssoEnforced: true, emergencyMethodsRequired: true, totpEnabled: true, passkeys: blockedPasskeys });
    await expect(methods.getByText(t.ownerPolicy, { exact: true })).toBeVisible();
    await expect(button(t.removePassword)).toBeDisabled();
    await expect(button(c.changePassword)).toBeEnabled();
    await expectScreen(page, heading);

    await show({ passwordReauthenticationAllowed: false, passkeys: blockedPasskeys });
    await expect(methods.getByText(t.noVerification)).toBeVisible();
    await expect(methods.getByRole("link", { name: c.login, exact: true })).toHaveAttribute("href", `/${locale}/login`);
    for (const name of [c.changePassword, t.removePassword, t.addPasskey]) await expect(button(name)).toBeDisabled();
    await expectScreen(page, heading);

    // A provider return that still needs MFA; the stored intent is public metadata, not a proof.
    const intentID = randomUUID();
    await page.evaluate(({ locale, intentID }) => sessionStorage.setItem("swr-account-intent", JSON.stringify({
      intent: { id: intentID, kind: "link", target: "google", locale },
      userID: "00000000-0000-0000-0000-000000000001", origin: location.origin, expiresAt: Date.now() + 60_000,
    })), { locale, intentID });
    await page.goto(`/${locale}/account?reauth=mfa&intent=${intentID}`);
    await expect(page.getByRole("dialog").getByText(t.mfaHelp, { exact: true })).toBeVisible();
    await expect(page.getByRole("dialog").getByRole("button")).toHaveText([t.verify, t.verifyAgain, c.cancel]);
    await expectScreen(page, heading);
  });
}
