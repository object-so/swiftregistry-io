import { chromium, request } from "@playwright/test";
import { readFileSync, mkdirSync } from "node:fs";
import { resolve } from "node:path";

let phase = "configuration";
const requireTrue = (value) => { if (!value) throw new Error("Live onboarding assertion failed"); };
function origin(raw, hosts) {
  const url = new URL(raw);
  requireTrue(url.protocol === "http:" && hosts.includes(url.hostname) && !url.username && !url.password
    && url.pathname === "/" && !url.search && !url.hash);
  return url.origin;
}
async function main() {
  requireTrue(process.env.RUN_ONBOARDING_LIVE_TESTS === "1");
  const runID = process.env.ONBOARDING_LIVE_RUN_ID;
  requireTrue(typeof runID === "string" && /^[a-f0-9]{16}$/.test(runID));
  const locale = process.env.ONBOARDING_LIVE_LOCALE ?? "en";
  const mode = process.env.ONBOARDING_LIVE_MODE ?? "desktop-dark";
  requireTrue(["ko", "en", "ja"].includes(locale) && ["desktop-dark", "mobile-light"].includes(mode));
  const theme = mode === "desktop-dark" ? "dark" : "light";
  const app = origin(process.env.ONBOARDING_LIVE_APP_URL, ["127.0.0.1", "localhost", "[::1]"]);
  const fixture = origin(process.env.ONBOARDING_LIVE_CONTROL_URL,
    ["127.0.0.1", "localhost", "onboarding-fixture"]);
  const scope = `onb-${runID}`;
  const email = `onboarding-live-${runID}@example.test`;
  const password = "Onboarding-fixture-only-42!";
  const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
  const api = await request.newContext();
  let browser;
  let identityVerified = false;
  try {
    phase = "fixture identity";
    const marker = await api.get(`${fixture}/fixture`, { maxRedirects: 0 });
    requireTrue(marker.ok());
    const identity = await marker.json();
    requireTrue(identity.fixture === "onboarding-publish" && identity.runID === runID);
    identityVerified = true;
    phase = "synthetic account arrangement";
    const csrf = await api.get(`${app}/api/auth/csrf`, { maxRedirects: 0 });
    requireTrue(csrf.ok());
    const csrfToken = (await csrf.json()).token;
    requireTrue(typeof csrfToken === "string");
    const signup = await api.post(`${app}/api/auth/signup`, { maxRedirects: 0,
      headers: { Origin: app, "X-CSRF-Token": csrfToken }, data: { email, password, name: "Onboarding fixture" } });
    requireTrue(signup.status() === 202);
    browser = await chromium.launch();
    const context = await browser.newContext({
      viewport: mode === "desktop-dark" ? { width: 1280, height: 900 } : { width: 390, height: 844 }, colorScheme: theme,
    });
    await context.addInitScript((value) => localStorage.setItem("theme", value), theme);
    let externalRequests = 0;
    await context.route("**/*", async (route) => {
      if (new URL(route.request().url()).origin !== app) { externalRequests++; await route.abort(); }
      else await route.continue();
    });
    const page = await context.newPage();
    const shots = resolve(process.env.ONBOARDING_LIVE_OUTPUT ?? "/tmp/onboarding-live-shots");
    mkdirSync(shots, { recursive: true });
    async function capture(name) {
      requireTrue(await page.locator("html").getAttribute("data-theme") === theme);
      requireTrue(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      await page.screenshot({ path: resolve(shots, `${name}.png`), fullPage: true });
    }
    phase = "real browser login";
    await page.goto(`${app}/${locale}/login`);
    await page.getByLabel(t.auth.email, { exact: true }).fill(email);
    await page.getByLabel(t.auth.password, { exact: true }).fill(password);
    await page.getByRole("button", { name: t.auth.login, exact: true }).click();
    await page.waitForURL(`${app}/${locale}/dashboard`);
    phase = "scope and organization";
    await page.goto(`${app}/${locale}/onboarding`);
    await capture("welcome");
    await page.getByRole("button", { name: t.onboarding.onbContinue, exact: true }).click();
    await page.getByLabel(t.onboarding.scopeNameLabel).fill(scope);
    await capture("scope");
    await page.getByRole("button", { name: t.onboarding.onbContinue, exact: true }).click();
    await page.getByLabel(t.dash.create.orgName, { exact: true }).fill("Onboarding fixture");
    await capture("organization");
    const [organization] = await Promise.all([
      page.waitForResponse((response) => response.url().endsWith("/api/orgs") && response.request().method() === "POST"),
      page.getByRole("button", { name: t.dash.create.submit, exact: true }).click(),
    ]);
    requireTrue(organization.status() === 201);
    requireTrue((await organization.json()).slug === scope);
    await page.getByText(t.onboarding.noPackages, { exact: true }).waitFor();
    phase = "explicit minimum permission token";
    await page.getByRole("textbox", { name: t.tokens.nameLabel }).fill("fixture-token");
    requireTrue(await page.getByRole("button", { name: t.tokens.create, exact: true }).isDisabled());
    phase = "real package preparation";
    const prepare = t.dash.packageManagement.prepare;
    const form = page.getByRole("form", { name: prepare.title });
    requireTrue(await form.getByLabel(prepare.scope, { exact: true }).inputValue() === scope);
    await form.getByLabel(prepare.name, { exact: true }).fill("mypackage");
    await form.getByRole("combobox", { name: prepare.visibility }).click();
    await page.getByRole("option", { name: t.dash.packageManagement.public, exact: true }).click();
    const [prepared] = await Promise.all([
      page.waitForResponse(response => /\/api\/orgs\/[^/]+\/packages$/.test(response.url()) && response.request().method() === "POST"),
      form.getByRole("button", { name: prepare.submit, exact: true }).click(),
    ]);
    requireTrue(prepared.status() === 201 && Boolean(prepared.request().headers()["x-csrf-token"]));
    const pkg = await prepared.json();
    requireTrue(pkg.scope === scope && pkg.name === "mypackage" && pkg.visibility === "public" && typeof pkg.id === "string");
    const packageChoice = page.getByRole("checkbox", { name: `${scope}.mypackage`, exact: true });
    await packageChoice.waitFor();
    requireTrue(!(await packageChoice.isChecked()));
    requireTrue(await page.getByRole("textbox", { name: t.tokens.nameLabel }).inputValue() === "fixture-token");
    requireTrue(await page.getByRole("button", { name: t.tokens.create, exact: true }).isDisabled());
    await packageChoice.check();
    await page.getByRole("combobox", { name: `${t.tokens.packageAccess}: ${scope}.mypackage` }).click();
    await page.getByRole("option", { name: t.tokens.publish, exact: true }).click();
    phase = "explicit minimum permission token";
    const [created] = await Promise.all([
      page.waitForResponse((response) => /\/api\/orgs\/[^/]+\/tokens$/.test(response.url()) && response.request().method() === "POST"),
      page.getByRole("button", { name: t.tokens.create, exact: true }).click(),
    ]);
    requireTrue(created.status() === 201 && Boolean(created.request().headers()["x-csrf-token"]));
    const data = await created.json();
    requireTrue(typeof data.token === "string" && /^swr_[A-Za-z0-9_-]{43}$/.test(data.token));
    requireTrue(Array.isArray(data.scopes) && data.scopes.length === 2
      && data.scopes.includes("package:read") && data.scopes.includes("package:publish"));
    requireTrue(Array.isArray(data.packages) && data.packages.length === 1
      && data.packages[0].packageID === pkg.id && data.packages[0].permission === "publish");
    phase = "real S3 publish and SwiftPM consumer";
    const published = await fetch(`${fixture}/publish`, { method: "POST", redirect: "error",
      headers: { "Content-Type": "application/json", "X-Onboarding-Fixture": runID },
      body: JSON.stringify({ token: data.token, scope }) });
    requireTrue(published.status === 201 && (await published.json()).passed === true);
    phase = "real package refresh without retained secret";
    await page.reload();
    await page.getByRole("button", { name: `Onboarding fixture (${scope})`, exact: true }).click();
    const registered = page.locator("section").filter({ has: page.getByRole("heading", { name: t.onboarding.registered, exact: true }) });
    await registered.getByText(`${scope}.mypackage`, { exact: true }).waitFor();
    requireTrue(await page.evaluate((secret) => !location.search && !location.hash && ![
      document.body.textContent, document.cookie, ...Object.values(localStorage), ...Object.values(sessionStorage),
    ].some((value) => value?.includes(secret)), data.token));
    requireTrue(!(await context.cookies()).some((cookie) => cookie.value.includes(data.token)));
    data.token = "";
    requireTrue(externalRequests === 0);
    await capture("published-package");
  } finally {
    try { if (browser) await browser.close(); }
    finally {
      try {
        if (identityVerified) await api.post(`${fixture}/complete`, {
          maxRedirects: 0, headers: { "X-Onboarding-Fixture": runID } });
      } finally { await api.dispose(); }
    }
  }
  console.log("PASS real browser organization/package/token → S3 publish → fresh SwiftPM resolve/run → real package list; external requests0");
}
main().catch(() => { console.error(`Live onboarding failed during fixed phase: ${phase}`); process.exitCode = 1; });
