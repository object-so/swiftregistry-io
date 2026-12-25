import { randomUUID } from "node:crypto";
import { expect, test, type Page } from "@playwright/test";
import { expectScreen, expectVariant, messages, screenCases, useScreen } from "./screen";

// #587, #607: organization, credential and first screens with data. Responses come from mock-api-server.mjs.
const orgID = "00000000-0000-0000-0000-0000000000a1";
const query = `?org=${orgID}`;

async function signIn(page: Page, session: string) {
  await page.context().addCookies([{ name: "swr_session", value: session, domain: "127.0.0.1", path: "/" }]);
}

async function seed(page: Page, path: string, data: object, method = "POST") {
  const { token } = await (await page.request.get("/api/auth/csrf")).json();
  const response = await page.request.fetch(`/api/orgs/${orgID}/${path}`, { method, data, headers: { "X-CSRF-Token": token } });
  expect(response.ok(), path).toBe(true);
  return response.json();
}

for (const { locale, theme, width, height } of screenCases) test.describe(`${locale} ${theme} ${width}x${height}`, () => {
  const t = messages(locale);
  let errors: string[];
  test.beforeEach(async ({ page }) => {
    errors = [];
    page.on("pageerror", error => errors.push(error.message));
    await useScreen(page, { theme, width, height });
  });
  test.afterEach(() => { expect(errors).toEqual([]); });

  test("members, invitation and team with a member", async ({ page }, info) => {
    const main = page.getByRole("main"), groups = t.team.groups;
    await signIn(page, `e2e-account-team-teams-screen-${randomUUID()}`);
    await seed(page, "invitations", { email: "release-engineering-invitation@example.invalid", role: "admin" });
    const team = await seed(page, "teams", { name: "Shared mobile networking and package distribution platform team" });
    await page.goto(`/${locale}/team${query}`);
    await expectVariant(page, locale, theme);
    const heading = main.getByRole("heading", { level: 1, name: t.team.title, exact: true });
    await expect(main.getByText("mina@example.invalid", { exact: true })).toBeVisible();
    await expect(main.getByRole("region", { name: t.team.pending, exact: true })).toContainText("release-engineering-invitation@example.invalid");
    const region = main.getByRole("region", { name: groups.title, exact: true });
    await region.getByRole("button").filter({ hasText: team.name }).click();
    await region.getByRole("combobox", { name: groups.member, exact: true }).click();
    await page.getByRole("option", { name: "Mina · mina@example.invalid", exact: true }).click();
    await region.getByRole("button", { name: groups.addMember, exact: true }).click();
    await expect(region.getByText("mina@example.invalid", { exact: true })).toBeVisible();
    await expectScreen(page, heading);
    await page.evaluate(() => window.scrollTo({ top: 0, left: 0, behavior: "instant" }));
    await page.screenshot({ path: info.outputPath("team.png"), fullPage: true });
    await region.getByRole("button", { name: groups.delete, exact: true }).click();
    await expect(region.getByRole("group", { name: groups.delete, exact: true })).toContainText(groups.deleteConfirm.replace("{name}", team.name));
    await expectScreen(page, heading, ["idle status"]);
  });

  test("token selection, issued token, service account and revocation", async ({ page }, info) => {
    const main = page.getByRole("main"), name = "ci-release-publish";
    await signIn(page, `e2e-account-team-tokens-screen-${randomUUID()}`);
    await seed(page, "service-accounts", { name: "Release automation" });
    await page.goto(`/${locale}/tokens${query}`);
    await expectVariant(page, locale, theme);
    const heading = main.getByRole("heading", { level: 1, name: t.tokens.title, exact: true });
    await expect(main.getByText("Synthetic read-only CI", { exact: true })).toBeVisible();
    await expect(main.getByRole("heading", { name: "Release automation", exact: true })).toBeVisible();
    await main.getByRole("textbox", { name: t.tokens.nameLabel, exact: true }).fill(name);
    await main.getByRole("checkbox", { name: "acme.kit", exact: true }).check();
    await expectScreen(page, heading, ["idle status"]);
    await page.screenshot({ path: info.outputPath("tokens.png"), fullPage: true });
    await main.getByRole("button", { name: t.tokens.create, exact: true }).click();
    await expect(main.getByText(t.tokens.createdOnce, { exact: true })).toBeVisible();
    await expect(main.getByText(/^swr_fixture_token_/)).toBeVisible();
    await expectScreen(page, heading, ["idle status"]);
    await main.getByRole("button", { name: `${t.tokens.revoke}: ${name}`, exact: true }).click();
    await expect(page.getByRole("dialog", { name: t.tokens.revoke, exact: true })).toContainText(t.tokens.revokeHelp);
    await expectScreen(page, heading, ["idle status"]);
    await page.screenshot({ path: info.outputPath("tokens-revoke.png") });
  });

  test("enforced SSO configuration and its form", async ({ page }, info) => {
    const main = page.getByRole("main"), copy = t.sso;
    await signIn(page, `e2e-account-team-sso-screen-${randomUUID()}`);
    const issuer = "https://idp.example.invalid/realms/organization";
    await seed(page, "sso", { protocol: "oidc", enabled: true, enforced: true, issuer, client_id: "fixture-client",
      discovery_url: `${issuer}/.well-known/openid-configuration`, allowed_domains: ["example.invalid"], client_secret: "fixture-secret-only" }, "PUT");
    await page.goto(`/${locale}/sso${query}`);
    await expectVariant(page, locale, theme);
    const heading = main.getByRole("heading", { level: 1, name: copy.title, exact: true });
    await expect(main.getByText(copy.active, { exact: true })).toHaveCount(2);
    await expect(main.getByRole("note")).toContainText(copy.emergencyPreparation);
    await expectScreen(page, heading);
    await main.getByRole("button", { name: copy.configure, exact: true }).click();
    await expect(main.getByLabel(copy.issuer, { exact: true })).toHaveValue(issuer);
    await expect(main.getByText(copy.secretStored, { exact: true })).toBeVisible();
    await expect(main.getByLabel(copy.enforce, { exact: true })).toBeChecked();
    await expectScreen(page, heading);
    await page.screenshot({ path: info.outputPath("sso.png"), fullPage: true });
  });

  test("organization settings, saved name and deletion confirmation", async ({ page }, info) => {
    const main = page.getByRole("main"), copy = t.settings;
    await signIn(page, `e2e-account-team-settings-screen-${randomUUID()}`);
    const deletions: string[] = [];
    page.on("request", request => { if (request.method() === "DELETE") deletions.push(request.url()); });
    await page.goto(`/${locale}/settings${query}`);
    await expectVariant(page, locale, theme);
    const heading = main.getByRole("heading", { level: 1, name: copy.title, exact: true });
    await expect(main.getByLabel(copy.slug, { exact: true })).toHaveValue("acme");
    await main.getByLabel(copy.name, { exact: true }).fill("Acme Mobile Platform");
    await main.getByRole("button", { name: copy.save, exact: true }).click();
    await expect(main.getByRole("status")).toHaveText(copy.saved);
    await expectScreen(page, heading);
    await page.screenshot({ path: info.outputPath("settings.png"), fullPage: true });
    await main.getByRole("button", { name: copy.deleteOrg, exact: true }).click();
    await expect(page.getByRole("dialog", { name: copy.deleteConfirm, exact: true })).toBeVisible();
    await expectScreen(page, heading);
    await page.screenshot({ path: info.outputPath("settings-delete.png") });
    expect(deletions).toEqual([]);
  });

  test("audit history on a full first page and the last page", async ({ page }, info) => {
    const main = page.getByRole("main"), copy = t.audit;
    await signIn(page, "e2e-packages-signing-audit-history");
    await page.goto(`/${locale}/audit${query}`);
    await expectVariant(page, locale, theme);
    const heading = main.getByRole("heading", { level: 1, name: copy.title, exact: true }), rows = main.getByRole("listitem");
    await expect(rows).toHaveCount(50);
    for (const action of ["package.publish", "token.issued", "org.member.role_changed", "publish.signing_policy.rejected"] as const)
      await expect(rows.filter({ hasText: copy.action[action] }).first()).toBeVisible();
    await expectScreen(page, heading);
    await page.screenshot({ path: info.outputPath("audit.png") });
    await main.getByRole("link", { name: `${copy.nextPage} →`, exact: true }).click();
    await expect(rows).toHaveCount(1);
    await expect(main.getByRole("link", { name: `← ${copy.prevPage}`, exact: true })).toBeVisible();
    await expectScreen(page, heading);
  });

  test("package creation form and result", async ({ page }, info) => {
    const main = page.getByRole("main"), labels = t.dash.packageManagement, copy = labels.prepare;
    await signIn(page, `e2e-packages-signing-create-${randomUUID()}`);
    await page.goto(`/${locale}/dashboard/packages/new${query}`);
    await expectVariant(page, locale, theme);
    const heading = main.getByRole("heading", { level: 1, name: copy.title, exact: true });
    const form = main.getByRole("form", { name: copy.title, exact: true });
    await expect(form.getByLabel(copy.scope, { exact: true })).toHaveValue("acme");
    await expect(form.getByRole("combobox", { name: copy.visibility, exact: true })).toHaveText(labels.private);
    await form.getByLabel(copy.name, { exact: true }).fill("networking-client");
    await expectScreen(page, heading);
    await page.screenshot({ path: info.outputPath("package-new.png"), fullPage: true });
    await form.getByRole("button", { name: copy.submit, exact: true }).click();
    await expect(main.getByText(copy.success, { exact: true })).toBeVisible();
    await expect(main.getByText(`acme.networking-client · ${labels.private}`, { exact: true })).toBeVisible();
    await expect(main.getByRole("link", { name: `${copy.tokens} →`, exact: true })).toHaveAttribute("href", `/${locale}/tokens${query}`);
    await expectScreen(page, heading);
  });

  test("dashboard and package list with a released and an empty package", async ({ page }, info) => {
    const main = page.getByRole("main"), labels = t.dash.packageManagement;
    await signIn(page, `e2e-packages-signing-list-${randomUUID()}`);
    await seed(page, "packages", { scope: "acme", name: "networking-client", visibility: "private" });
    await page.goto(`/${locale}/dashboard${query}`);
    await expectVariant(page, locale, theme);
    for (const name of ["acme.kit", "acme.networking-client"]) await expect(main.getByText(name, { exact: true })).toBeVisible();
    await expect(main.getByRole("link", { name: `Acme ${t.dash.role.owner}` })).toHaveAttribute("aria-current", "page");
    await expectScreen(page, main.getByRole("heading", { level: 1, name: t.dash.greeting.replace("{name}", "Alex"), exact: true }));
    await page.screenshot({ path: info.outputPath("dashboard.png"), fullPage: true });

    // 서버가 허용하는 가장 긴 이름에도 가로로 넘치지 않는다.
    const longest = "a".repeat(100);
    await seed(page, "packages", { scope: "acme", name: longest, visibility: "private" });
    await page.goto(`/${locale}/dashboard${query}`);
    await expect(main.getByText(`acme.${longest}`, { exact: true })).toBeVisible();
    await expectScreen(page, main.getByRole("heading", { level: 1, name: t.dash.greeting.replace("{name}", "Alex"), exact: true }));

    await page.goto(`/${locale}/dashboard/packages${query}`);
    for (const label of [labels.package, labels.latest, labels.versions, labels.signing]) await expect(main.getByRole("columnheader", { name: label, exact: true })).toBeVisible();
    const row = (name: string) => main.getByRole("row").filter({ has: page.getByRole("link", { name, exact: true }) });
    await expect(row("acme.kit").getByRole("cell")).toHaveText([`acme.kit${labels.public}`, "1.0.0", "1", labels.signed]);
    await expect(row("acme.networking-client").getByRole("cell")).toHaveText([`acme.networking-client${labels.private}`, "—", "0", labels.unsigned]);
    await expectScreen(page, main.getByRole("heading", { level: 1, name: labels.title, exact: true }));
    await page.screenshot({ path: info.outputPath("packages.png"), fullPage: true });
  });

  test("dashboard without and with several organizations", async ({ page }) => {
    const main = page.getByRole("main");
    await signIn(page, "e2e-organization-roles-empty");
    await page.goto(`/${locale}/dashboard`);
    await expectVariant(page, locale, theme);
    await expect(main.getByText(t.dash.empty, { exact: true })).toBeVisible();
    await expectScreen(page, main.getByRole("heading", { level: 1, name: t.dash.noMemberships, exact: true }));
    await signIn(page, "e2e-organization-roles-many");
    await page.goto(`/${locale}/dashboard`);
    for (const role of ["owner", "admin", "member"] as const) await expect(main.getByText(t.dash.role[role], { exact: true })).toBeVisible();
    await expectScreen(page, main.getByRole("heading", { level: 1, name: t.dash.chooseOrganization, exact: true }));
  });

  test("public home", async ({ page }, info) => {
    const main = page.getByRole("main"), copy = t.home;
    expect((await page.goto(`/${locale}`))?.status()).toBe(200);
    await expectVariant(page, locale, theme);
    const heading = main.getByRole("heading", { level: 1 });
    await expect(heading).toContainText(copy.title1);
    await expect(heading).toContainText(copy.title2);
    for (const name of [copy.problemTitle, copy.solTitle, copy.howTitle, copy.secTitle, copy.ctaTitle]) await expect(main.getByRole("heading", { name, exact: true })).toBeVisible();
    await expect(main.getByTestId("hero-terminal")).toContainText("https://registry.swiftregistry.io");
    await expectScreen(page, heading);
    await page.screenshot({ path: info.outputPath("home.png"), fullPage: true });
  });
});
