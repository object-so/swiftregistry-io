import { readFileSync } from "node:fs";
import { expect, test, type Page } from "@playwright/test";
import type { components } from "../lib/api/management";
import type { Dictionary } from "../lib/i18n";

function operatorCopy(locale: "en" | "ja" | "ko"): Dictionary["operatorAuth"] {
  const dictionary: Dictionary = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
  return dictionary.operatorAuth;
}

const en = operatorCopy("en");
const ja = operatorCopy("ja");
const ko = operatorCopy("ko");

const rpId = "admin.localhost";
const origin = `http://${rpId}:${Number(process.env.E2E_PORT ?? 3100)}`;
const csrf = `${"n".repeat(32)}.${"a".repeat(64)}`;
const invitationToken = "fixture_invitation_".padEnd(40, "a");
const account = { id: "00000000-0000-0000-0000-0000000000e1", name: "Fixture Operator", email: "operator@example.invalid" };
const enrollment = {
  accountID: account.id,
  options: {
    rp: { id: rpId, name: "Swift Registry E2E" },
    user: { id: "Zml4dHVyZS1vcGVyYXRvcg", name: account.email, displayName: account.name },
    challenge: Buffer.alloc(32, 1).toString("base64url"),
    pubKeyCredParams: [{ type: "public-key", alg: -7 }],
    timeout: 10_000,
    attestation: "none",
    authenticatorSelection: { residentKey: "required", userVerification: "required", requireResidentKey: true },
    excludeCredentials: [],
  },
} satisfies components["schemas"]["OperatorEnrollmentOptions"];
const authentication = {
  rpId,
  challenge: Buffer.alloc(32, 2).toString("base64url"),
  timeout: 10_000,
  userVerification: "required",
} satisfies components["schemas"]["OperatorAuthenticationOptions"];

const consoleMenus = (t: Dictionary["operatorAuth"]) => [
  t.overview, t.audit.title, t.payment.title, t.releaseQuarantine.title, t.policy,
];

async function mockOperator(page: Page, {
  role = "support",
  signedIn = false,
  loginStatus = 200,
}: {
  role?: "support" | "superadmin";
  signedIn?: boolean;
  loginStatus?: 200 | 401;
} = {}) {
  const me: components["schemas"]["OperatorMe"] = {
    account: { ...account, roles: [role] },
    allowedActions: role === "superadmin" ? ["invite", "cancelPayment", "quarantineRelease", "restoreRelease"] : [],
    roleTargets: [],
  };

  await page.route(`${origin}/api/operator/**`, async route => {
    const request = route.request();
    const path = new URL(request.url()).pathname.replace("/api/operator/auth/", "");
    const method = request.method();
    if (method === "POST") expect(await request.headerValue("x-csrf-token")).toBe(csrf);

    switch (`${method} ${path}`) {
      case "GET csrf":
        return route.fulfill({ json: { token: csrf } });
      case "GET me":
        return signedIn ? route.fulfill({ json: me }) : route.fulfill({ status: 401, json: { status: 401 } });
      case "POST passkey/options":
        return route.fulfill({ json: authentication });
      case "POST passkey": {
        const { credential } = request.postDataJSON();
        expect(credential).toMatchObject({ type: "public-key", response: { signature: expect.any(String) } });
        signedIn = loginStatus === 200;
        return route.fulfill({ status: loginStatus, json: signedIn ? me : { status: loginStatus } });
      }
      case "POST invitation/verify":
        expect(request.postDataJSON()).toEqual({ token: invitationToken });
        return route.fulfill({ json: enrollment });
      case "POST invitation/complete":
        expect(request.postDataJSON()).toMatchObject({
          accountID: account.id,
          name: account.name,
          credential: { type: "public-key", response: { attestationObject: expect.any(String) } },
        });
        return route.fulfill({ status: 204 });
      case "POST logout":
        expect(await request.headerValue("x-operator-account-id")).toBe(account.id);
        signedIn = false;
        return route.fulfill({ status: 204 });
      default:
        throw new Error(`Unexpected operator API request: ${method} ${request.url()}`);
    }
  });

  return { expire: () => { signedIn = false; } };
}

async function withAuthenticator(page: Page, run: () => Promise<void>) {
  const cdp = await page.context().newCDPSession(page);
  try {
    await cdp.send("WebAuthn.enable");
    await cdp.send("WebAuthn.addVirtualAuthenticator", {
      options: {
        protocol: "ctap2",
        transport: "internal",
        hasResidentKey: true,
        hasUserVerification: true,
        isUserVerified: true,
        automaticPresenceSimulation: true,
      },
    });
    await run();
  } finally {
    await cdp.detach();
  }
}

async function seedPasskey(page: Page) {
  // Register a discoverable credential with Chromium for this RP before exercising sign-in.
  await page.evaluate(({ user, challenge, ...options }) => navigator.credentials.create({
    publicKey: {
      ...options,
      user: { ...user, id: Uint8Array.from(atob(user.id), c => c.charCodeAt(0)) },
      challenge: Uint8Array.from(atob(challenge.replace(/-/g, "+").replace(/_/g, "/")), c => c.charCodeAt(0)),
      excludeCredentials: [],
    },
  }).then(credential => {
    if (!credential) throw new Error("Fixture passkey registration was canceled");
  }), enrollment.options);
}

async function expectNoHorizontalOverflow(page: Page) {
  await page.evaluate(() => document.fonts.ready.then(() => undefined));
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
}

for (const path of ["operator-login", "operator-invitation", "operator-recovery", "operator"]) {
  test(`the customer host returns 404 for ${path}`, async ({ request }) => {
    const response = await request.get(`/ko/${path}`, { maxRedirects: 0 });
    expect(response.status()).toBe(404);
  });
}

test("Korean desktop: passkey sign-in opens the superadmin console", async ({ page }) => {
  const t = ko;
  await page.setViewportSize({ width: 1280, height: 900 });
  await mockOperator(page, { role: "superadmin" });
  await withAuthenticator(page, async () => {
    await page.goto(`${origin}/ko/operator-login`);
    await expect(page.getByRole("heading", { name: t.title, exact: true })).toBeVisible();
    await seedPasskey(page);
    await expectNoHorizontalOverflow(page);
    await page.getByRole("button", { name: t.submit, exact: true }).click();

    await expect(page).toHaveURL(`${origin}/ko/operator`);
    await expect(page.getByRole("heading", { name: t.identityTitle })).toBeVisible();
    await expect(page.getByText(t.roles.superadmin, { exact: true })).toBeVisible();
    const nav = page.getByRole("navigation", { name: t.eyebrow });
    await expect(nav.getByRole("link")).toHaveText(consoleMenus(t));
    await expectNoHorizontalOverflow(page);
  });
});

test("English mobile: a 401 rejects the passkey sign-in", async ({ page }) => {
  const t = en;
  await page.setViewportSize({ width: 390, height: 844 });
  await mockOperator(page, { loginStatus: 401 });
  await withAuthenticator(page, async () => {
    await page.goto(`${origin}/en/operator-login`);
    await seedPasskey(page);
    await page.getByRole("button", { name: t.submit, exact: true }).click();

    await expect(page.getByRole("main").getByRole("alert")).toHaveText(t.denied);
    await expect(page).toHaveURL(`${origin}/en/operator-login`);
    await expectNoHorizontalOverflow(page);
  });
});

test("Japanese mobile: invitation removes the fragment and registers a passkey", async ({ page }) => {
  const t = ja;
  await page.setViewportSize({ width: 390, height: 844 });
  await mockOperator(page);
  await withAuthenticator(page, async () => {
    const url = `${origin}/ja/operator-invitation`;
    await page.goto(`${url}#token=${invitationToken}`);
    await expect(page.getByRole("heading", { name: t.enrollment.title, exact: true })).toBeVisible();
    await expect(page).toHaveURL(url);
    await page.getByRole("button", { name: t.enrollment.verify }).click();
    await page.getByRole("textbox", { name: t.enrollment.name }).fill(account.name);
    await expectNoHorizontalOverflow(page);
    await page.getByRole("button", { name: t.enrollment.register }).click();

    await expect(page.getByRole("heading", { name: t.enrollment.completeTitle })).toBeVisible();
    await expect(page.getByText(t.enrollment.completeBody)).toBeVisible();
    await expect(page.getByRole("link", { name: t.back })).toHaveAttribute("href", "/ja/operator-login");
    await expectNoHorizontalOverflow(page);
  });
});

test("English desktop: an invitation without a token cannot be verified", async ({ page }) => {
  const t = en;
  await page.setViewportSize({ width: 1280, height: 900 });
  await mockOperator(page);
  await page.goto(`${origin}/en/operator-invitation`);

  await expect(page.getByRole("main").getByRole("alert")).toHaveText(t.enrollment.invalid);
  await expect(page.getByRole("button", { name: t.enrollment.verify })).toBeDisabled();
  await expectNoHorizontalOverflow(page);
});

test("Korean recovery offers contact and return to sign-in at both widths", async ({ page }) => {
  const t = ko;
  await page.setViewportSize({ width: 1280, height: 900 });
  await mockOperator(page);
  await page.goto(`${origin}/ko/operator-recovery`);

  await expect(page.getByRole("heading", { name: t.recoveryTitle })).toBeVisible();
  await expect(page.getByRole("link", { name: t.contact })).toHaveAttribute("href", "mailto:contact@object.so");
  await expectNoHorizontalOverflow(page);
  await page.setViewportSize({ width: 390, height: 844 });
  await expectNoHorizontalOverflow(page);
  await page.getByRole("link", { name: t.back }).click();
  await expect(page).toHaveURL(`${origin}/ko/operator-login`);
});

test("English mobile: support only sees the overview menu", async ({ page }) => {
  const t = en;
  await page.setViewportSize({ width: 390, height: 844 });
  await mockOperator(page, { signedIn: true });
  await page.goto(`${origin}/en/operator`);
  await expect(page.getByText(t.roles.support, { exact: true })).toBeVisible();

  await page.getByRole("combobox", { name: t.eyebrow }).click();
  await expect(page.getByRole("listbox").getByRole("option")).toHaveText([t.overview]);
  await expectNoHorizontalOverflow(page);
});

test("the operator console returns to sign-in when a live session expires", async ({ page }) => {
  const t = ja;
  const session = await mockOperator(page, { signedIn: true });
  await page.goto(`${origin}/ja/operator`);
  await expect(page.getByText(account.email)).toBeVisible();
  session.expire();
  // Refocusing the console triggers its session recheck without a document reload.
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));

  await expect(page).toHaveURL(`${origin}/ja/operator-login`);
  await expect(page.getByRole("heading", { name: t.title, exact: true })).toBeVisible();
});

test("logout ends the operator session and returns to sign-in", async ({ page }) => {
  const t = en;
  await mockOperator(page, { signedIn: true });
  await page.goto(`${origin}/en/operator`);
  const loggedOut = page.waitForResponse(response =>
    response.url() === `${origin}/api/operator/auth/logout` && response.request().method() === "POST");
  await page.getByRole("button", { name: t.logout, exact: true }).click();

  expect((await loggedOut).status()).toBe(204);
  await expect(page).toHaveURL(`${origin}/en/operator-login`);
  await page.goto(`${origin}/en/operator`);
  await expect(page).toHaveURL(`${origin}/en/operator-login`);
});
