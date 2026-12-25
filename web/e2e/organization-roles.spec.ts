import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { expect, test, type Page } from "@playwright/test";
import type { Dictionary } from "../lib/i18n";

const { dash, billing, error }: Dictionary = JSON.parse(readFileSync(new URL("../messages/en.json", import.meta.url), "utf8"));

// #587 N4. Each browser starts with a dedicated session on the real Next auth path.
const organizations = [
  { role: "owner", id: "00000000-0000-0000-0000-0000000000d1", name: "Matrix Owner", slug: "matrix-owner", pkg: "matrixowner.fixture-kit" },
  { role: "admin", id: "00000000-0000-0000-0000-0000000000d2", name: "Matrix Admin", slug: "matrix-admin", pkg: "matrixadmin.fixture-kit" },
  { role: "member", id: "00000000-0000-0000-0000-0000000000d3", name: "Matrix Member", slug: "matrix-member", pkg: "matrixmember.fixture-kit" },
] as const;
const [owner, admin] = organizations;
const dashboard = "/en/dashboard";
const packages = `${dashboard}/packages`;
const t = dash.packageManagement;

async function signInAs(page: Page, session: "empty" | "single" | "many" | `demotion-${string}`) {
  await page.context().addCookies([{
    name: "swr_session",
    value: `e2e-organization-roles-${session}`,
    domain: "127.0.0.1",
    path: "/",
    httpOnly: true,
  }]);
}

test("zero organizations shows the signed-in empty state and creation link", async ({ page }) => {
  await signInAs(page, "empty");
  await page.goto(dashboard);
  const main = page.getByRole("main");

  await expect(page).toHaveURL(url => url.pathname === dashboard && url.search === "");
  await expect(main.getByRole("heading", { name: dash.noMemberships })).toBeVisible();
  await expect(main.getByRole("link", { name: dash.create.newTitle })).toHaveAttribute("href", `${dashboard}/new`);
  await expect(page.getByRole("combobox", { name: dash.memberships })).toHaveCount(0);
  await expect(main.getByRole("heading", { name: dash.packages, exact: true })).toHaveCount(0);
});

test("one organization is selected automatically and shows its package data", async ({ page }) => {
  await signInAs(page, "single");
  await page.goto(dashboard);

  await expect(page).toHaveURL(url => url.pathname === dashboard && url.search === `?org=${owner.id}`);
  await expect(page.getByRole("combobox", { name: dash.memberships })).toContainText(owner.name);
  await expect(page.getByRole("main").getByText(owner.pkg, { exact: true })).toBeVisible();
});

test("multiple organizations require selection and show the membership roles", async ({ page }) => {
  await signInAs(page, "many");
  await page.goto(dashboard);
  const main = page.getByRole("main");

  await expect(page).toHaveURL(url => url.pathname === dashboard && url.search === "");
  await expect(main.getByRole("heading", { name: dash.chooseOrganization })).toBeVisible();
  for (const org of organizations) {
    const link = main.getByRole("link", { name: `${org.name} ${dash.role[org.role]}`, exact: true });
    await expect(link).toHaveAttribute("href", `${dashboard}?org=${org.id}`);
    await expect(link).not.toHaveAttribute("aria-current", "page");
    await expect(main.getByText(org.pkg, { exact: true })).toHaveCount(0);
  }
});

for (const org of organizations) {
  test(`${org.role} sees the package and the controls allowed for the role`, async ({ page }) => {
    await signInAs(page, "many");
    await page.goto(`${packages}?org=${org.id}`);
    const main = page.getByRole("main");
    await expect(main.getByRole("link", { name: org.pkg, exact: true })).toBeVisible();

    const prepare = main.getByRole("link", { name: `${t.prepare.title} →`, exact: true });
    if (org.role === "member") await expect(prepare).toHaveCount(0);
    else await expect(prepare).toHaveAttribute("href", `${packages}/new?org=${org.id}`);

    const response = await page.goto(`/en/billing?org=${org.id}`);
    if (org.role === "owner") {
      expect(response?.status()).toBe(200);
      await expect(main.getByRole("heading", { name: billing.usage, exact: true })).toBeVisible();
    } else {
      expect(response?.status()).toBe(404);
      await expect(main.getByRole("heading", { name: billing.usage, exact: true })).toHaveCount(0);
    }
  });
}

test("switching organizations discards the previous package data and search state", async ({ page }) => {
  await signInAs(page, "many");
  await page.goto(`${packages}?org=${owner.id}`);
  const main = page.getByRole("main");
  const search = main.getByRole("textbox", { name: t.search });
  const previousPackage = main.getByRole("link", { name: owner.pkg, exact: true });
  await expect(previousPackage).toBeVisible();
  await search.fill(owner.pkg);
  await expect(previousPackage).toBeVisible();

  const switcher = page.getByRole("combobox", { name: dash.memberships, exact: true });
  await switcher.click();
  await page.getByRole("option", { name: `${admin.name} · ${admin.slug}`, exact: true }).click();

  await expect(page).toHaveURL(url => url.pathname === packages && url.search === `?org=${admin.id}`);
  await expect(switcher).toContainText(admin.name);
  await expect(main.getByRole("link", { name: admin.pkg, exact: true })).toBeVisible();
  await expect(previousPackage).toHaveCount(0);
  await expect(search).toHaveValue("");
});

// #587 N10. The browser keeps one session while the API lowers its role, as another owner would.
for (const role of ["admin", "member"] as const) {
  test(`an owner demoted to ${role} gets no owner content from documents, navigation or the session recheck`, async ({ page }) => {
    await signInAs(page, `demotion-${randomUUID()}`);
    const main = page.getByRole("main"), nav = page.getByRole("navigation", { name: dash.navigation });
    const usage = main.getByRole("heading", { name: billing.usage, exact: true });
    const prepare = main.getByRole("link", { name: `${t.prepare.title} →`, exact: true });
    const billingPath = `/en/billing?org=${owner.id}`;
    // Owner data that each server-rendered document contains before the change.
    const ownerDocuments = [
      [billingPath, "2026-10-30T10:00:00Z"],
      [`/en/tokens?org=${owner.id}`, "Synthetic read-only CI"],
      [`/en/audit?org=${owner.id}`, "Synthetic E2E audit event"],
    ];
    const ownerRole = '\\"role\\":\\"owner\\"';
    const read = async (path: string) => {
      const response = await page.request.get(path);
      expect(response.headers()["cache-control"], path).toContain("no-store");
      return { status: response.status(), html: await response.text() };
    };
    for (const [path, data] of ownerDocuments) {
      const { status, html } = await read(path);
      expect(status, path).toBe(200);
      expect(html.includes(data) && html.includes(ownerRole), path).toBe(true);
    }
    await page.goto(`${packages}?org=${owner.id}`);
    await expect(prepare).toBeVisible();
    await nav.getByRole("link", { name: dash.nav.billing, exact: true }).click();
    await expect(usage).toBeVisible();
    await nav.getByRole("link", { name: dash.nav.packages, exact: true }).click();
    await expect(prepare).toBeVisible();

    const { token } = await (await page.request.get("/api/auth/csrf")).json();
    const change = await page.request.patch(`/api/orgs/${owner.id}/members/00000000-0000-0000-0000-000000000001`,
      { data: { role }, headers: { "X-CSRF-Token": token } });
    expect(change.status()).toBe(200);

    // The billing screen was already rendered for the owner in this tab; opening it again must ask the server.
    await nav.getByRole("link", { name: dash.nav.billing, exact: true }).click();
    await expect(page.getByRole("heading", { name: error.title, exact: true })).toBeVisible();
    await expect(page.locator("html")).toHaveAttribute("lang", "en");
    await expect(page.getByRole("main")).toHaveCount(1);
    await expect(nav).toBeVisible();
    await expect(page).toHaveURL(url => url.pathname + url.search === billingPath);
    await expect(usage).toHaveCount(0);
    for (const [path, data] of ownerDocuments) {
      const { status, html } = await read(path);
      expect(status, path).toBe(404);
      expect(html.includes(data) || html.includes(ownerRole), path).toBe(false);
    }
    expect((await read(`${packages}/new?org=${owner.id}`)).status).toBe(role === "admin" ? 200 : 404);

    // Going back restores the client-cached owner render without a request, so history navigation must recheck access.
    await page.goBack();
    const recheck = page.getByRole("dialog", { name: "Session verification" });
    await expect(recheck.getByRole("status")).toContainText("organization access has changed");
    await recheck.getByRole("button", { name: "Reload page", exact: true }).click();
    await expect(recheck).toHaveCount(0);
    await expect(main.getByRole("link", { name: owner.pkg, exact: true })).toBeVisible();
    await expect(prepare).toHaveCount(role === "admin" ? 1 : 0);
  });
}
