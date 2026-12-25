import { randomUUID } from "node:crypto";
import type { components } from "../lib/api/management";
import { incidentFixture } from "./incident-fixture.mjs";
import { expect, expectAnonymousRegistryRequest, test } from "./public-registry";
import { expectScreen, expectVariant, messages, screenCases, useScreen } from "./screen";

// #580, #587, #607: screens that earlier captures opened only without data.
const orgID = "00000000-0000-0000-0000-0000000000a1";
const integration = {
  id: "00000000-0000-0000-0000-0000000000f3", organizationID: orgID, name: "Fixture Artifactory",
  baseURL: "https://artifactory.example.invalid/artifactory/api/swift/swift-virtual", repositoryKey: "swift-virtual",
  storeType: "virtual", authReference: { kind: "environmentVariable", identifier: "FIXTURE_ARTIFACTORY_TOKEN" },
} satisfies components["schemas"]["JFrogIntegration"];
const config = {
  registries: JSON.stringify({ registries: { "[default]": { url: integration.baseURL } }, version: 1 }, null, 2),
  credentialHint: "Synthetic hint that the screen must not show",
} satisfies components["schemas"]["JFrogConfig"];
const report = {
  dependencies: [
    { repositoryURL: "https://github.com/example-organization/resolved-package", status: "resolved", resolvedScope: "acme", resolvedName: "kit" },
    { repositoryURL: "https://github.com/example-organization/package-without-a-mirror-mapping", status: "registry_miss" },
    { repositoryURL: "https://git.example.invalid/internal/package", status: "not_public" },
  ],
  violationCount: 1, pass: false, invalidURLs: ["not a repository url"],
} satisfies components["schemas"]["MirrorReport"];

for (const { locale, theme, width, height } of screenCases) test.describe(`${locale} ${theme} ${width}x${height}`, () => {
  const t = messages(locale);
  test.beforeEach(async ({ page }) => {
    await useScreen(page, { theme, width, height });
  });

  test("status history and incident detail with a published incident", async ({ page, baseURL }, info) => {
    // Production reads incidents only from an HTTPS origin; the E2E build inlines its HTTP origin.
    const secure = "https://app.example.test";
    await page.route("**/_next/static/**/*.js", async route => {
      const response = await route.fetch(), body = await response.text();
      await route.fulfill({ response, body: body.includes("/api/status/incidents") ? body.replaceAll(baseURL!, secure) : body });
    });
    await page.route(`${secure}/api/status/incidents**`, async route => {
      await expectAnonymousRegistryRequest(route.request());
      const response = await route.fetch({ url: route.request().url().replace(secure, baseURL!) });
      await route.fulfill({ response, headers: { ...response.headers(),
        "Access-Control-Allow-Origin": baseURL!, "Access-Control-Expose-Headers": "Content-Version" } });
    });
    const { incident } = t.status, main = page.getByRole("main");
    await page.goto(`/${locale}/status`);
    await expectVariant(page, locale, theme);
    const link = main.getByRole("link", { name: incidentFixture.title[locale], exact: true });
    await expect(link).toHaveAttribute("href", `/${locale}/status/incidents/${incidentFixture.id}`);
    await expect(main.getByText(incident.severities.degraded, { exact: true })).toBeVisible();
    await expectScreen(page, main.getByRole("heading", { name: t.status.title, exact: true }));
    await page.screenshot({ path: info.outputPath("status.png"), fullPage: true });

    await link.click();
    const title = main.getByRole("heading", { level: 1, name: incidentFixture.title[locale], exact: true });
    await expect(title).toBeVisible();
    // A direct document request also passes the server-side existence check.
    expect((await page.reload())?.status()).toBe(200);
    await expect(main.getByText(incident.severities.degraded, { exact: true })).toBeVisible();
    for (const component of ["package-downloads", "cdn"] as const) await expect(main.getByText(incident.components[component], { exact: true })).toBeVisible();
    // Newest update first.
    await expect(main.locator("ol > li p")).toHaveText([...incidentFixture.updates].reverse().map(update => update.text[locale]));
    await expect(main.getByText(incidentFixture.rootCause[locale], { exact: true })).toBeVisible();
    await expect(main.getByText(incidentFixture.prevention[locale], { exact: true })).toBeVisible();
    await expectVariant(page, locale, theme);
    await expectScreen(page, title);
    await page.screenshot({ path: info.outputPath("incident.png"), fullPage: true });
    // Link prefetches may still be loading chunks through the first route.
    await page.unrouteAll({ behavior: "wait" });
  });

  test("public release detail with a checksum, manifest and archive", async ({ page }, info) => {
    const main = page.getByRole("main");
    expect((await page.goto(`/${locale}/packages/acme/complete/2.1.0`))?.status()).toBe(200);
    await expect(main.getByText(t.releaseDetail.available, { exact: true })).toBeVisible();
    await expect(main.locator("time")).toHaveAttribute("datetime", "2026-11-01T09:30:00Z");
    await expect(main.getByText("0123456789abcdef".repeat(4), { exact: true })).toBeVisible();
    await expect(main.getByRole("region", { name: `${t.codeBlock.region} (Package.swift)` })).toContainText('name: "complete"');
    await expect(main.getByText("https://registry.example.test/acme/complete/2.1.0.zip", { exact: true })).toBeVisible();
    await expect(main.getByText(t.signingUI.unavailable, { exact: true })).toHaveCount(0);
    await expectVariant(page, locale, theme);
    await expectScreen(page, main.getByRole("heading", { level: 1, name: "acme.complete 2.1.0", exact: true }));
    await page.screenshot({ path: info.outputPath("public-release.png"), fullPage: true });
  });

  test.describe("signed in", () => {
    test.beforeEach(async ({ page }) => {
      await page.context().addCookies([{ name: "swr_session", value: `e2e-observe-integrate-${randomUUID()}`, domain: "127.0.0.1", path: "/" }]);
    });

    test("JFrog integration with its configuration, sync state and connection result", async ({ page }, info) => {
      const copy = t.jfrogIntegration, main = page.getByRole("main");
      await page.route(`**/api/orgs/${orgID}/integrations/jfrog**`, route => route.fulfill({ json: [integration] }));
      await page.route(`**/api/orgs/${orgID}/integrations/jfrog/${integration.id}/*`, route => {
        const action = new URL(route.request().url()).pathname.split("/").at(-1);
        return route.fulfill({ json: action === "config" ? config : action === "sync"
          ? { state: "idle" } satisfies components["schemas"]["JFrogSyncResult"]
          : { reachable: true, authenticated: null, status: "ok", detail: "Synthetic" } satisfies components["schemas"]["JFrogConnectionResult"] });
      });
      await page.goto(`/${locale}/dashboard/integrations/jfrog?org=${orgID}`);
      await expect(main.getByRole("heading", { name: integration.name, exact: true })).toBeVisible();
      await expect(main.getByText(integration.baseURL, { exact: true })).toBeVisible();
      await expect(main.getByRole("region", { name: copy.sync, exact: true })).toContainText(copy.syncStates.idle);
      await expect(main.getByRole("region", { name: `${t.codeBlock.region} (registries.json)` })).toContainText(integration.baseURL);
      await expect(main.getByText(copy.credentialHints.environmentVariable.replace("{name}", integration.authReference.identifier), { exact: true })).toBeVisible();
      await expect(main.getByText(config.credentialHint)).toHaveCount(0);
      // A 2xx probe does not prove the token was accepted.
      await main.getByLabel(copy.token, { exact: true }).fill("synthetic-token");
      await main.getByRole("button", { name: copy.test, exact: true }).click();
      await expect(main.getByText(copy.results.okUnverified, { exact: true })).toBeVisible();
      await expect(main.getByLabel(copy.token, { exact: true })).toHaveValue("");
      await expectVariant(page, locale, theme);
      await expectScreen(page, main.getByRole("heading", { name: copy.title, exact: true }));
      await page.evaluate(() => window.scrollTo(0, 0));
      await page.screenshot({ path: info.outputPath("jfrog.png"), fullPage: true });
    });

    test("mirror profiles and a failing mirror report", async ({ page }, info) => {
      const copy = t.mirrors, main = page.getByRole("main");
      await page.route(`**/api/orgs/${orgID}/mirror-report`, route => route.fulfill({ json: report }));
      await page.goto(`/${locale}/dashboard/mirrors?org=${orgID}`);
      for (const [name, kind] of [["Internal Git", "git"], ["Internal registry", "registry"]] as const) {
        await main.getByText(name, { exact: true }).click();
        await expect(main.getByRole("listitem").filter({ hasText: name })).toContainText(copy.kind[kind]);
      }
      await main.getByLabel(copy.live.dependencies, { exact: true }).fill([...report.dependencies.map(item => item.repositoryURL), ...report.invalidURLs].join("\n"));
      await main.getByRole("button", { name: copy.live.run, exact: true }).click();
      await expect(main.getByText(copy.report.failSummary, { exact: true })).toBeVisible();
      await expect(main.getByText(copy.report.violations.replace("{count}", "1"), { exact: true })).toBeVisible();
      for (const { status } of report.dependencies) await expect(main.getByText(copy.report.status[status], { exact: true })).toBeVisible();
      await expect(main.getByText(report.invalidURLs[0], { exact: true })).toBeVisible();
      await expectVariant(page, locale, theme);
      await expectScreen(page, main.getByRole("heading", { name: copy.title, exact: true }));
      await page.evaluate(() => window.scrollTo(0, 0));
      await page.screenshot({ path: info.outputPath("mirrors.png"), fullPage: true });
    });
  });
});
