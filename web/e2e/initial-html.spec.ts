import { messages } from "./screen";
import { expect, test } from "@playwright/test";
import { incidentFixture } from "./incident-fixture.mjs";

test.use({ javaScriptEnabled: false });
for (const locale of ["ko", "en", "ja"] as const) {
  test(`public documents without JavaScript (${locale})`, async ({ page }) => {
    for (const [path, text] of [
      ["status", incidentFixture.title[locale]],
      [`status/incidents/${incidentFixture.id}`, incidentFixture.rootCause[locale]],
      ["packages/acme/complete/2.1.0", 'name: "complete"'],
      ["packages?q=networkkit", "acme.networkkit"],
    ]) {
      const response = await page.goto(`/${locale}/${path}`);
      expect(response?.status()).toBe(200);
      expect(response?.headers()["cache-control"]).toContain("no-store");
      expect(await page.locator("main").innerText()).toContain(text);
    }
    expect((await page.goto(`/${locale}/status/incidents/missing`))?.status()).toBe(404);
    await expect(page.locator("main")).toBeVisible();
  });

  for (const path of ["status/incidents/missing", "packages/acme/missing", "packages/acme/widgets/9.9.9",
    "legal/unknown", "docs/unknown", "no-such-page"]) {
    test(`direct localized 404 without scripts: ${locale}/${path}`, async ({ page }) => {
      const missing = `/${locale}/${path}`;
      const response = await page.goto(missing);
      expect(response?.status()).toBe(404);
      expect(response?.headers()["cache-control"]).toContain("no-store");
      await expect(page.locator("main")).toHaveCount(1);
      await expect(page.locator("main h1")).toHaveText(messages(locale).error.title);
      await expect(page.locator('main a[href="/' + locale + '"]')).toBeVisible();
      await expect(page).toHaveURL(new RegExp(missing + "$"));
    });
  }
}

for (const locale of ["ko", "en", "ja"] as const) {
  test(`auth, session isolation and server forms without JavaScript (${locale})`, async ({ page, context }) => {
    const t = messages(locale);
    const main = page.locator("main");
    async function document(path: string, title: string) {
      const response = await page.goto(`/${locale}/${path}`);
      expect(response?.status()).toBe(200);
      expect(response?.headers()["cache-control"]).toContain("no-store");
      await expect(main.locator("h1")).toHaveText(title);
      return response!;
    }
    for (const [path, title] of [["login", t.auth.loginTitle], ["signup", t.auth.signupTitle]]) {
      await document(path, title);
      await expect(main.locator('form[method="post"] input[type="email"]')).toBeVisible();
      await expect(main.locator('form[method="post"] input[type="password"]')).toBeVisible();
    }
    for (const [path, title] of [
      ["forgot-password", t.recovery.forgotTitle], ["reset-password", t.recovery.resetTitle],
      ["verify-email", t.recovery.verifyTitle], ["invite", t.team.inviteAcceptTitle],
    ]) {
      const response = await document(path + "#token=fragment-only-fixture", title);
      expect(await response.text()).not.toContain("fragment-only-fixture");
      expect(await main.innerText()).toContain("JavaScript");
    }
    const dashboard = "dashboard?org=00000000-0000-0000-0000-0000000000a1";
    const session = `e2e-account-team-tokens-initial-${locale}`;
    await context.addCookies([{ name: "swr_session", value: session, domain: "127.0.0.1", path: "/" }]);
    const signedIn = await document(dashboard, t.dash.greeting.replace("{name}", "Alex"));
    expect(signedIn.headers()["cache-control"]).toContain("private");
    expect(await main.innerText()).toContain("Acme");
    expect(await signedIn.text()).not.toContain(session);
    for (const [path, title] of [
      ["onboarding", t.onboarding.onbWelcomeTitle], ["dashboard/new", t.dash.create.newTitle], ["settings", t.settings.title],
      ["account", t.account.title], ["team", t.team.title], ["tokens", t.tokens.title],
      ["billing", t.billing.title], ["scopes", t.scopes.title], ["audit", t.audit.title], ["sso", t.sso.title],
    ]) await document(path, title);
    const observation = t.dash.observation;
    for (const [path, title, detail] of [
      ["packages", t.dash.packageManagement.title, "acme.kit"],
      ["packages/acme/kit", t.dash.packageManagement.manage, "1.0.0"],
      ["analytics", observation.titles.analytics, "acme.kit"],
      ["integrations/jfrog", t.jfrogIntegration.title, "Fixture Artifactory"],
      ["security", observation.titles.security, "GHSA-fixture"],
    ]) {
      const response = await document("dashboard/" + path, title);
      expect(response.headers()["cache-control"]).toContain("private");
      expect(await main.innerText()).toContain(detail);
    }
    const signing = t.signingUI;
    const org = "00000000-0000-0000-0000-0000000000a1";
    for (const [path, title, detail] of [
      ["signing", signing.title, signing.certificates + ": 1"],
      ["signing/certificates", signing.certificates, "acme package signing"],
      ["signing/certificates/ca-cert", "acme package signing", "01020304"],
      ["signing/trust-roots", signing.trustRoots, signing.empty],
      [`signing/releases/${org}/acme/kit?org=${org}&version=1.0.0`, signing.release, "acme package signing"],
    ]) {
      const response = await document("dashboard/" + path, title);
      expect(response.headers()["cache-control"]).toContain("private");
      expect(await main.innerText()).toContain(detail);
      expect(await response.text()).not.toContain(session);
    }
    await context.clearCookies();
    const anonymous = await document(dashboard, t.auth.loginTitle);
    expect(new URL(anonymous.url()).pathname).toBe(`/${locale}/login`);
    expect(await anonymous.text()).not.toContain("dev@example.com");
  });
}

test("direct operator HTML is isolated from customer sessions, other hosts and action grants", async ({ request }) => {
  const port = process.env.E2E_PORT ?? "3100";
  const admin = "admin.localhost:" + port;
  const ordinary = "127.0.0.1:" + port;
  const customer = "swr_session=e2e-fake-session-signing";
  const operator = "__Host-swr_operator_session=operator-html-fixture";
  for (const locale of ["ko", "en", "ja"]) {
    for (const [host, cookie, visible] of [
      [admin, customer, false], [admin, operator + "; " + customer, true], [ordinary, operator, false],
    ] as const) {
      const result = await request.get(`/${locale}/operator`, {
        headers: { Host: host, Cookie: cookie, Accept: "text/html" }, maxRedirects: 0,
      });
      expect(result.status()).toBe(host === admin ? 200 : 404);
      expect(result.headers()["cache-control"]).toContain("no-store");
      const raw = await result.text();
      const html = raw.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, "");
      if (visible) {
        expect(html).toContain("overview@example.invalid");
        expect(html).toContain(messages(locale).operatorAuth.roles.auditor);
      } else expect(raw).not.toContain("overview@example.invalid");
      expect(raw).not.toContain("operator-html-fixture");
      expect(raw).not.toContain("dev@example.com");
      expect(raw).not.toContain("not-for-overview@example.invalid");
    }
  }
});
