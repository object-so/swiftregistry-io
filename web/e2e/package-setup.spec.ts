import { test, expect, type Page, type APIRequestContext } from "@playwright/test";
import { readFileSync } from "node:fs";
import type { Dictionary } from "../lib/i18n";

type Locale = "ko" | "en" | "ja";
type Theme = "dark" | "light";
async function setup(page: Page, request: APIRequestContext, locale: Locale, theme: Theme, width: number, retry: number, scenario: "form" | "journey") {
  const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")) as Dictionary;
  const slug = `setup-${scenario}-${locale}-${theme}-${width}-${retry}`;
  const cookie = `swr_session=e2e-account-team-${slug}`;
  // Arrange an owner in the synthetic API; the test starts at the real package route.
  const csrf = await request.get("/api/auth/csrf", { headers: { Cookie: cookie } });
  expect(csrf.ok()).toBe(true);
  const organization = await request.post("/api/orgs", {
    headers: { Cookie: cookie, "X-CSRF-Token": (await csrf.json()).token },
    data: { name: `Package setup ${locale} ${theme} ${width}`, slug, claimScope: true },
  });
  expect(organization.status()).toBe(201);
  const orgID = (await organization.json()).id as string;
  await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
  await page.addInitScript(value => localStorage.setItem("theme", value), theme);
  await page.context().addCookies([{ name: "swr_session", value: cookie.split("=")[1], domain: "127.0.0.1", path: "/" }]);
  await page.goto(`/${locale}/dashboard/packages/new?org=${orgID}`);
  await expect(page.getByRole("heading", { level: 1, name: t.dash.packageManagement.prepare.title, exact: true })).toBeVisible();
  await expect(page.locator("html")).toHaveAttribute("data-theme", theme);
  return { t, slug, orgID };
}

for (const locale of ["ko", "en", "ja"] as const) {
  for (const theme of ["dark", "light"] as const) {
    for (const width of [390, 768, 1280]) {
      test(`${locale} standalone package form ${theme} ${width}`, async ({ page, request }, testInfo) => {
        const { t, slug, orgID } = await setup(page, request, locale, theme, width, testInfo.retry, "form");
        const c = t.dash.packageManagement.prepare;
        const form = page.getByRole("form", { name: c.title, exact: true });
        await expect(form.getByLabel(c.scope, { exact: true })).toHaveValue(slug);
        await expect(form.getByRole("combobox", { name: c.visibility })).toHaveText(t.dash.packageManagement.private);
        await expect(form.getByText(c.visibility, { exact: true })).toBeVisible();
        await form.getByLabel(c.name, { exact: true }).fill("network-" + "a".repeat(72));
        await form.getByRole("combobox", { name: c.visibility }).click();
        await page.getByRole("option", { name: t.dash.packageManagement.public, exact: true }).click();
        const geometry = await form.evaluate(root => {
          const card = root.closest(".sr-card")!;
          const visible = (node: Element) => node.getClientRects().length > 0 && getComputedStyle(node).visibility !== "hidden";
          return {
            overflow: document.documentElement.scrollWidth > innerWidth,
            nativeSelects: root.querySelectorAll("select").length,
            padding: getComputedStyle(card).paddingTop,
            radius: getComputedStyle(card).borderRadius,
            controls: [...root.querySelectorAll("input, [role=combobox], button")].filter(visible).map(node => node.getBoundingClientRect().height),
          };
        });
        expect(geometry.overflow).toBe(false);
        expect(geometry.nativeSelects).toBe(0);
        expect(geometry.padding).toBe(width === 390 ? "16px" : "24px");
        expect(geometry.radius).toBe("14px");
        expect(geometry.controls.every(height => height >= 44)).toBe(true);
        await page.screenshot({ path: testInfo.outputPath("package-preparation.png"), fullPage: true });
        expect(new URL(page.url()).searchParams.get("org")).toBe(orgID);
      });
    }
  }
}

test("standalone package creation reaches the same organization's token permissions", async ({ page, request }, testInfo) => {
  const { t, slug, orgID } = await setup(page, request, "en", "dark", 1280, testInfo.retry, "journey");
  const c = t.dash.packageManagement.prepare;
  const form = page.getByRole("form", { name: c.title, exact: true });
  await form.getByLabel(c.name, { exact: true }).fill("network-kit");
  await form.getByRole("combobox", { name: c.visibility }).click();
  await page.getByRole("option", { name: t.dash.packageManagement.public, exact: true }).click();
  const [prepared] = await Promise.all([
    page.waitForResponse(response => new URL(response.url()).pathname === `/api/orgs/${orgID}/packages` && response.request().method() === "POST"),
    form.getByRole("button", { name: c.submit, exact: true }).click(),
  ]);
  expect(prepared.status()).toBe(201);
  expect(prepared.request().headers()["x-csrf-token"]).toBeTruthy();
  expect(prepared.request().postDataJSON()).toEqual({ scope: slug, name: "network-kit", visibility: "public" });
  const pkg = await prepared.json();
  await expect(page.getByText(c.success, { exact: true })).toBeVisible();
  const tokenLink = page.getByRole("link", { name: `${c.tokens} →`, exact: true });
  await expect(tokenLink).toHaveAttribute("href", `/en/tokens?org=${orgID}`);
  await tokenLink.click();
  await expect(page).toHaveURL(url => url.pathname === "/en/tokens" && url.searchParams.get("org") === orgID);
  await expect(page.getByRole("heading", { level: 1, name: t.tokens.title, exact: true })).toBeVisible();
  const choice = page.getByRole("checkbox", { name: `${slug}.network-kit`, exact: true });
  await expect(choice).not.toBeChecked();
  await page.getByRole("textbox", { name: t.tokens.nameLabel }).fill("package-route-token");
  await expect(page.getByRole("button", { name: t.tokens.create, exact: true })).toBeDisabled();
  await choice.check();
  await page.getByRole("combobox", { name: `${t.tokens.packageAccess}: ${slug}.network-kit` }).click();
  await page.getByRole("option", { name: t.tokens.publish, exact: true }).click();
  const [issued] = await Promise.all([
    page.waitForResponse(response => new URL(response.url()).pathname === `/api/orgs/${orgID}/tokens` && response.request().method() === "POST"),
    page.getByRole("button", { name: t.tokens.create, exact: true }).click(),
  ]);
  expect(issued.status()).toBe(201);
  expect(issued.request().postDataJSON()).toEqual({ name: "package-route-token", scopes: ["package:read", "package:publish"], packages: [{ packageID: pkg.id, permission: "publish" }] });
  expect(new URL(page.url()).searchParams.get("org")).toBe(orgID);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
});
