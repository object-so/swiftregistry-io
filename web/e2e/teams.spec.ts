import { test, expect, type Page, type TestInfo } from "@playwright/test";
import { readFileSync } from "node:fs";
import { randomUUID } from "node:crypto";

const orgID = "00000000-0000-0000-0000-0000000000a1";

async function capture(page: Page, testInfo: TestInfo, name: string) {
  const position = await page.evaluate(() => ({ x: scrollX, y: scrollY }));
  await page.evaluate(() => window.scrollTo({ top: 0, left: 0, behavior: "instant" }));
  await page.screenshot({ path: testInfo.outputPath(name), fullPage: true });
  await page.evaluate(({ x, y }) => window.scrollTo({ left: x, top: y, behavior: "instant" }), position);
}

// Mock-backed browser contract. PostgreSQL tests separately prove production authorization and persistence.
for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 768, 1280]) {
  test(`${locale} Team lifecycle ${theme} ${width}`, async ({ page }, testInfo) => {
    const dictionary = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
    const t = dictionary.team.groups;
    const initialName = width === 390 ? "Shared mobile networking and package distribution platform team" : "Mobile team";
    await page.setViewportSize({ width, height: width === 1280 ? 900 : 844 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-teams-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
    await page.goto(`/${locale}/team?org=${orgID}`);
    await expect(page.getByRole("heading", { level: 1 })).toHaveText(dictionary.team.title);
    await page.getByRole("link", { name: dictionary.team.jumpTeams, exact: true }).click();
    const region = page.getByRole("region", { name: t.title, exact: true });
    await expect(region.getByRole("heading", { name: t.title, exact: true })).toBeFocused();
    const headingBox = await region.getByRole("heading", { name: t.title, exact: true }).boundingBox();
    expect(headingBox?.y).toBeGreaterThanOrEqual(60);
    await expect(region.getByText(t.empty, { exact: true })).toBeVisible();
    const panel = await region.getByLabel(t.name, { exact: true }).evaluate(input => {
      const style = getComputedStyle(input.closest("form")!);
      return { padding: style.padding, radius: style.borderRadius, inputHeight: input.getBoundingClientRect().height };
    });
    expect(panel).toEqual({ padding: "24px", radius: "14px", inputHeight: 44 });
    await region.getByLabel(t.name, { exact: true }).fill(initialName);
    await region.getByRole("button", { name: t.create, exact: true }).click();
    const teamToggle = region.getByRole("button").filter({ hasText: initialName });
    await teamToggle.click();
    await expect(region.getByText(t.noMembers, { exact: true })).toBeVisible();
    await expect(teamToggle).toBeFocused();
    if (width === 390) expect((await teamToggle.boundingBox())?.width).toBeGreaterThanOrEqual(260);
    const combo = region.getByRole("combobox", { name: t.member, exact: true });
    await expect(region.locator("select")).toHaveCount(0);
    await combo.click();
    await page.getByRole("option", { name: "Mina · mina@example.invalid", exact: true }).click();
    await region.getByRole("button", { name: t.addMember, exact: true }).click();
    await expect(region.getByText("mina@example.invalid", { exact: true })).toBeVisible();
    await expect(combo).toBeFocused();
    const activeHeights = await region.locator("button, input").evaluateAll(elements => elements.map(element => element.getBoundingClientRect().height));
    expect(activeHeights.every(height => height >= 44)).toBe(true);
    await capture(page, testInfo, "team-member.png");

    const remove = region.getByRole("button", { name: t.remove, exact: true });
    await remove.click();
    const removeConfirmation = region.getByRole("group", { name: t.remove, exact: true });
    await expect(removeConfirmation.getByRole("button", { name: t.remove, exact: true })).toBeFocused();
    await page.keyboard.press("Escape");
    await expect(removeConfirmation).toHaveCount(0);
    await expect(remove).toBeFocused();
    await remove.click();
    await removeConfirmation.getByRole("button", { name: t.remove, exact: true }).click();
    await expect(region.getByText(t.noMembers, { exact: true })).toBeVisible();

    await region.getByRole("button", { name: t.rename, exact: true }).click();
    const rename = region.getByLabel(t.name, { exact: true }).last();
    await expect(rename).toBeFocused();
    await rename.fill("Mobile SDK team");
    await region.getByRole("button", { name: t.save, exact: true }).click();
    await expect(region.getByRole("button", { name: /Mobile SDK team/ })).toBeVisible();
    await page.reload();
    await expect(region.getByRole("button", { name: /Mobile SDK team/ })).toBeVisible();
    expect(new URL(page.url()).searchParams.get("org")).toBe(orgID);
    const foreign = await page.request.get(`/api/orgs/${randomUUID()}/teams`);
    expect(foreign.status()).toBe(404);
    expect(await foreign.json()).not.toHaveProperty("name");

    await region.getByRole("button", { name: t.delete, exact: true }).click();
    const confirmation = region.getByRole("group", { name: t.delete, exact: true });
    await expect(confirmation).toContainText(t.deleteConfirm.replace("{name}", "Mobile SDK team"));
    await capture(page, testInfo, "team-delete-confirmation.png");
    await confirmation.getByRole("button", { name: t.delete, exact: true }).click();
    await expect(region.getByText(t.empty, { exact: true })).toBeVisible();
    await expect(region.getByRole("heading", { name: t.title, exact: true })).toBeFocused();
    await expect(page.getByText("mina@example.invalid", { exact: true })).toBeVisible();
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
    const heights = await region.locator("button, input").evaluateAll(elements => elements.map(element => element.getBoundingClientRect().height));
    expect(heights.every(height => height >= 44)).toBe(true);
    await capture(page, testInfo, "team-empty.png");
  });
}

for (const theme of ["dark", "light"]) for (const width of [390, 1280]) {
  test(`Team request states ${theme} ${width}`, async ({ page }, testInfo) => {
    const t = JSON.parse(readFileSync(new URL("../messages/en.json", import.meta.url), "utf8")).team.groups;
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.context().addCookies([{ name: "swr_session", value: `e2e-account-team-teams-risk-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
    const { token } = await (await page.request.get("/api/auth/csrf")).json();
    const created = await page.request.post(`/api/orgs/${orgID}/teams`, { headers: { "X-CSRF-Token": token }, data: { name: "Recovery team" } });
    expect(created.status()).toBe(201);
    const { id } = await created.json();
    const path = `**/api/orgs/${orgID}/teams/${id}/members`;
    await page.goto(`/en/team?org=${orgID}`);
    const region = page.getByRole("region", { name: t.title, exact: true });
    let finish: (() => Promise<void>) | undefined;
    await page.route(path, route => new Promise<void>(resolve => {
      finish = async () => { await route.fulfill({ status: 503, json: { status: 503 } }); resolve(); };
    }));
    await region.getByRole("button", { name: /Recovery team/ }).click();
    await expect(region.getByRole("status")).toHaveText(t.loading);
    await expect.poll(() => typeof finish).toBe("function");
    await capture(page, testInfo, "team-loading.png");
    await finish!();
    await expect(region.getByRole("alert")).toContainText(t.error);
    await expect(region.getByText(t.noMembers, { exact: true })).toHaveCount(0);
    await capture(page, testInfo, "team-error.png");
    await page.unroute(path);
    await region.getByRole("button", { name: t.retry, exact: true }).click();
    await expect(region.getByText(t.noMembers, { exact: true })).toBeVisible();
    await region.getByLabel(t.name, { exact: true }).fill("Private draft");
    await region.getByRole("button", { name: /Recovery team/ }).click();
    await page.route(path, route => route.fulfill({ status: 404, json: { status: 404 } }));
    await region.getByRole("button", { name: /Recovery team/ }).click();
    await expect(region.getByRole("alert")).toContainText(t.unavailable);
    await expect(region.getByRole("button", { name: /Recovery team/ })).toHaveCount(0);
    await expect(region.getByLabel(t.name, { exact: true })).toHaveCount(0);
    await capture(page, testInfo, "team-unavailable.png");
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
  });
}
