import { readFileSync } from "node:fs";
import { expect, test, type Page } from "@playwright/test";
import type { Dictionary } from "../lib/i18n";

const { dash, billing }: Dictionary = JSON.parse(readFileSync(new URL("../messages/en.json", import.meta.url), "utf8"));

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

async function signInAs(page: Page, session: "empty" | "single" | "many") {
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
