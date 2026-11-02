import { chromium, request } from "@playwright/test";
import { readFileSync, mkdirSync } from "node:fs";
import { resolve } from "node:path";

// No test-runner traces, error snapshots or exception dumps may retain the generated action/session secrets.
let phase = "configuration";
const requireTrue = (value) => { if (!value) throw new Error("Live recovery assertion failed"); };
function origin(raw, hosts) {
  const url = new URL(raw);
  requireTrue(url.protocol === "http:" && hosts.includes(url.hostname) && !url.username && !url.password
    && (url.pathname === "" || url.pathname === "/") && !url.search && !url.hash);
  return url.origin;
}
async function main() {
  requireTrue(process.env.RUN_RECOVERY_LIVE_TESTS === "1");
  const runID = process.env.RECOVERY_LIVE_RUN_ID;
  requireTrue(typeof runID === "string" && /^[a-f0-9]{12,32}$/.test(runID));
  const app = origin(process.env.RECOVERY_LIVE_APP_URL, ["127.0.0.1", "localhost", "[::1]"]);
  const mailpit = origin(process.env.MAILPIT_TEST_URL, ["mailpit", "127.0.0.1", "localhost", "[::1]"]);
  const email = `recovery-live-${runID}@example.test`;
  const dict = JSON.parse(readFileSync(new URL("../messages/en.json", import.meta.url), "utf8"));
  const t = dict.recovery;
  const api = await request.newContext();
  let browser, report;
  try {
    phase = "fixture identity";
    const marker = await api.get(`${app}/api/__recovery_fixture`, { maxRedirects: 0 });
    requireTrue(marker.ok());
    const identity = await marker.json();
    requireTrue(identity.fixture === "recovery-confirmation-only" && identity.runID === runID);
    phase = "mail receipt";
    const messages = await api.get(`${mailpit}/api/v1/messages`, { maxRedirects: 0 });
    requireTrue(messages.ok());
    const entries = (await messages.json()).messages;
    requireTrue(Array.isArray(entries));
    const links = {};
    for (const purpose of ["password_reset", "email_verification"]) {
      const message = entries.find((value) => value.Subject === `Live recovery fixture ${purpose}`
        && value.To?.some((address) => address.Address === email));
      requireTrue(Boolean(message?.ID));
      const response = await api.get(`${mailpit}/api/v1/message/${encodeURIComponent(message.ID)}`, { maxRedirects: 0 });
      requireTrue(response.ok());
      const received = await response.json();
      const link = new URL(received.Text.trim());
      requireTrue(link.origin === app && !link.search && link.hash.startsWith("#token="));
      links[purpose] = link.href;
    }
    browser = await chromium.launch();
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, colorScheme: "dark" });
    let externalRequests = 0;
    await context.route("**/*", async (route) => {
      if (new URL(route.request().url()).origin !== app) { externalRequests += 1; await route.abort(); }
      else await route.continue();
    });
    const page = await context.newPage();
    const secrets = Object.values(links).map((value) => new URLSearchParams(new URL(value).hash.slice(1)).get("token"));
    const shots = resolve(process.env.RECOVERY_LIVE_OUTPUT ?? "/tmp/recovery-live-shots");
    mkdirSync(shots, { recursive: true });
    let posts = 0;
    page.on("request", (value) => {
      if (value.method() === "POST" && /\/api\/auth\/(password-reset|email-verification)\/confirm$/.test(value.url())) posts += 1;
    });
    async function noSecretAddress() {
      requireTrue(await page.evaluate((values) => !location.hash && !location.search && !values.some((value) => [
        document.body.textContent, document.cookie, ...Object.values(localStorage), ...Object.values(sessionStorage),
      ].some((item) => item?.includes(value))), secrets));
    }
    async function login(password, succeeds) {
      await page.goto(`${app}/en/login`);
      await page.getByLabel(dict.auth.email, { exact: true }).fill(email);
      await page.getByLabel(dict.auth.password, { exact: true }).fill(password);
      await page.getByRole("button", { name: dict.auth.login, exact: true }).click();
      if (succeeds) await page.waitForURL(`${app}/en/dashboard`);
      else await page.getByText(dict.auth.error, { exact: true }).waitFor();
    }
    phase = "real login and session";
    await login("recovery-live-before-password", true);
    requireTrue((await context.cookies()).some((cookie) => cookie.name === "swr_session"));
    phase = "reset confirmation";
    const reset = await page.goto(links.password_reset);
    requireTrue(reset?.headers()["referrer-policy"] === "no-referrer" && reset.headers()["cache-control"]?.includes("no-store"));
    await page.getByLabel(t.newPassword, { exact: true }).waitFor();
    await noSecretAddress(); requireTrue(posts === 0);
    await page.screenshot({ path: resolve(shots, "live-reset-ready.png"), fullPage: true });
    await page.getByLabel(t.newPassword, { exact: true }).fill("recovery-live-after-password");
    await page.getByLabel(t.confirmPassword, { exact: true }).fill("recovery-live-after-password");
    await page.getByLabel(t.confirmPassword, { exact: true }).press("Enter");
    await page.getByText(t.resetDone, { exact: true }).waitFor();
    requireTrue(posts === 1);
    requireTrue(!(await context.cookies()).some((cookie) => ["swr_session", "swr_csrf", "__Host-swr_csrf"].includes(cookie.name)));
    phase = "session revocation and password change";
    await page.goto(`${app}/en/dashboard`);
    await page.waitForURL(`${app}/en/login`);
    await login("recovery-live-before-password", false);
    await login("recovery-live-after-password", true);
    phase = "verification confirmation";
    await page.goto(links.email_verification);
    await page.getByRole("button", { name: t.verifySubmit, exact: true }).waitFor();
    await noSecretAddress(); requireTrue(posts === 1);
    await page.screenshot({ path: resolve(shots, "live-verify-ready.png"), fullPage: true });
    await page.getByRole("button", { name: t.verifySubmit, exact: true }).press("Enter");
    await page.getByText(t.verificationDone, { exact: true }).waitFor();
    requireTrue(posts === 2);
    phase = "verified current email status";
    await page.goto(`${app}/en/verify-email`);
    await page.getByText(t.verificationDone, { exact: true }).waitFor();
    await page.screenshot({ path: resolve(shots, "live-verified-status.png"), fullPage: true });
    phase = "verification replay rejection";
    await page.goto(links.email_verification);
    await page.getByRole("button", { name: t.verifySubmit, exact: true }).waitFor();
    await page.getByRole("button", { name: t.verifySubmit, exact: true }).press("Enter");
    await page.getByRole("alert").filter({ hasText: t.invalidLink }).waitFor();
    phase = "reset replay rejection";
    await page.goto(links.password_reset);
    await page.getByLabel(t.newPassword, { exact: true }).fill("recovery-live-after-password");
    await page.getByLabel(t.confirmPassword, { exact: true }).fill("recovery-live-after-password");
    await page.getByLabel(t.confirmPassword, { exact: true }).press("Enter");
    await page.getByRole("alert").filter({ hasText: t.invalidReset }).waitFor();
    await noSecretAddress(); requireTrue(posts === 4);
    phase = "completed";
    requireTrue(externalRequests === 0);
    report = { result: "PASS", scope: "real Vapor/DB/Mailpit confirmation browser", explicitPosts: posts,
      sessionRevoked: true, passwordChanged: true, verifiedStatus: true, replayRejected: true,
      requestAdmission: "not exercised or activated", screenshots: 3, externalBrowserRequests: externalRequests };
  } finally {
    try { if (browser) await browser.close(); } finally { await api.dispose(); }
  }
  console.log(JSON.stringify(report));
}
main().catch(() => {
  // Deliberately omit Playwright call logs, URLs, payloads and raw transport errors.
  console.error(`Recovery live browser verification failed at phase: ${phase}`);
  process.exitCode = 1;
});
