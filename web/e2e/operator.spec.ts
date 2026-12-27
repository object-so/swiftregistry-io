import { readFileSync } from "node:fs";
import { expect, test, type Page } from "@playwright/test";
import type { components } from "../lib/api/management";
import type { Dictionary } from "../lib/i18n";
import { expectNoHorizontalOverflow, expectScreen, expectVariant, messages, screenCases } from "./screen";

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

const attemptID = "00000000-0000-4000-8000-0000000000a1";
const operationID = "00000000-0000-4000-8000-0000000000b1";
const releaseID = "00000000-0000-4000-8000-0000000000c1";
const roleTarget = { id: "00000000-0000-4000-8000-0000000000d1", email: "target@example.invalid" };
const release = { scope: "fixture", name: "fixture-kit", version: "1.0.0" };

async function mockOperator(page: Page, {
  role = "support",
  signedIn = false,
  loginStatus = 200,
  actionStatuses = [],
}: {
  role?: "support" | "superadmin";
  signedIn?: boolean;
  loginStatus?: 200 | 401;
  actionStatuses?: number[];
} = {}) {
  const submittedActions: string[] = [];
  const identity = (): components["schemas"]["OperatorMe"] => ({
    account: { ...account, roles: [role] },
    allowedActions: role === "superadmin" ? ["invite", "cancelInvitation", "grantRole", "revokeRole", "exportAudit",
      "cancelPayment", "closePaymentCancellation", "quarantineRelease", "restoreRelease"] : [],
    roleTargets: role === "superadmin" ? [roleTarget] : [],
  });

  await page.route(`${origin}/api/operator/**`, async route => {
    const request = route.request();
    const path = new URL(request.url()).pathname.replace("/api/operator/auth/", "");
    const method = request.method();
    if (method === "POST") expect(await request.headerValue("x-csrf-token")).toBe(csrf);

    switch (`${method} ${path}`) {
      case "GET csrf":
        return route.fulfill({ json: { token: csrf } });
      case "GET me":
        return signedIn ? route.fulfill({ json: identity() }) : route.fulfill({ status: 401, json: { status: 401 } });
      case "POST passkey/options":
        return route.fulfill({ json: authentication });
      case "POST passkey": {
        const { credential } = request.postDataJSON();
        expect(credential).toMatchObject({ type: "public-key", response: { signature: expect.any(String) } });
        signedIn = loginStatus === 200;
        return route.fulfill({ status: loginStatus, json: signedIn ? identity() : { status: loginStatus } });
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
      case "GET audit":
        return route.fulfill({ json: [{ id: operationID, actorID: account.id, subjectID: roleTarget.id,
          action: "operator.role.support.granted", outcome: "success", createdAt: "2026-12-25T00:00:00Z",
        }] satisfies components["schemas"]["OperatorAuditItem"][] });
      case "POST payment":
        return route.fulfill({ json: { attemptID, organizationID: account.id, paymentStatus: "paid",
          balanceWon: 9900, cancellationEnabled: false, pendingOperationID: operationID } });
      case "POST release":
        return route.fulfill({ json: { ...release, releaseID, quarantined: false } });
      case "POST action/options":
        return route.fulfill({ json: authentication });
      case "POST action": {
        const { action } = request.postDataJSON();
        submittedActions.push(action.kind);
        const status = actionStatuses.shift();
        if (status === undefined) throw new Error(`Unexpected operator action: ${action.kind}`);
        if (action.kind === "exportAudit" && status === 200) {
          expect(await request.headerValue("x-operator-account-id")).toBe(account.id);
          return route.fulfill({ json: { auditExport: [], operationID } });
        }
        return route.fulfill({ status, json: status === 200 ? { releaseID, quarantined: true } : { status } });
      }
      case "POST logout":
        expect(await request.headerValue("x-operator-account-id")).toBe(account.id);
        signedIn = false;
        return route.fulfill({ status: 204 });
      default:
        throw new Error(`Unexpected operator API request: ${method} ${request.url()}`);
    }
  });

  return { expire: () => { signedIn = false; }, demote: () => { role = "support"; }, submittedActions };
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

// #587 N10. The document carries no operator identity; the console reads the role after it loads.
test("a superadmin demoted to support loses the privileged sections on recheck and reload", async ({ page }) => {
  const t = en;
  const session = await mockOperator(page, { role: "superadmin", signedIn: true });
  const nav = page.getByRole("navigation", { name: t.eyebrow }), auditRow = page.getByRole("cell", { name: roleTarget.id });
  await page.goto(`${origin}/en/operator#operator-audit`);
  await expect(auditRow).toBeVisible();
  await expect(nav.getByRole("link")).toHaveText(consoleMenus(t));
  await expect(page.getByRole("heading", { name: t.policy, exact: true })).toBeVisible();

  const expectSupportOnly = async () => {
    await expect(page.locator("#operator-overview").getByText(t.roles.support, { exact: true })).toBeVisible();
    await expect(page.getByRole("main").getByRole("alert")).toHaveText(t.sectionDenied);
    await expect(nav.getByRole("link")).toHaveText([t.overview]);
    await expect(auditRow).toHaveCount(0);
    await expect(page.getByRole("heading", { name: t.policy, exact: true })).toHaveCount(0);
  };
  session.demote();
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await expectSupportOnly();

  const response = (await page.reload())!;
  expect(response.headers()["cache-control"]).toContain("no-store");
  const html = await response.text();
  for (const value of [account.email, roleTarget.id, roleTarget.email]) expect(html).not.toContain(value);
  await expectSupportOnly();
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

test("operator messages have the same non-empty keys in every language", () => {
  const keys = (value: object, path = ""): string[] => Object.entries(value).flatMap(([key, child]) =>
    typeof child === "object" ? keys(child, `${path}${key}.`) : child.trim() ? [path + key] : []).sort();
  expect(keys(en)).toEqual(keys(ko));
  expect(keys(ja)).toEqual(keys(ko));
});

test.describe("operator policy layout", () => {
  test.use({ hasTouch: true });
  const sizes = screenCases.flatMap(screen => screen.width === 390 ? [{ ...screen, width: 320 }, screen] : [screen]);
  for (const { locale, theme, width, height } of sizes) for (const motion of ["no-preference", "reduce"] as const) {
    test(`${locale} ${theme} ${width}x${height} ${motion}`, async ({ page }) => {
      const { operatorAuth: t, wordmark, actions } = messages(locale);
      await page.setViewportSize({ width, height });
      await page.emulateMedia({ reducedMotion: motion });
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      const { submittedActions } = await mockOperator(page, { signedIn: true, role: "superadmin" });
      await page.goto(`${origin}/${locale}/operator#operator-policy`);
      const roles = page.getByRole("group", { name: t.roleManagement.title, exact: true });
      await expect(roles.locator("legend")).toHaveText(t.roleManagement.title);
      await expectVariant(page, locale, theme);
      await expectScreen(page, page.getByRole("heading", { name: t.policy, exact: true }));

      const banner = page.getByRole("banner");
      const brand = banner.getByRole("link", { name: wordmark });
      const language = banner.getByRole("combobox", { name: actions.language });
      const toggle = banner.getByRole("button", { name: actions.theme });
      await brand.locator("img").evaluate((image: HTMLImageElement) => image.decode());
      const header = (await banner.boundingBox())!;
      const parts = [brand, banner.getByText(t.eyebrow, { exact: true }), language, toggle];
      const boxes = await Promise.all(parts.map(async part => {
        await expect(part).toBeVisible();
        return (await part.boundingBox())!;
      }));
      for (const [index, box] of boxes.entries()) {
        expect.soft(box.y - header.y).toBeGreaterThanOrEqual(12);
        expect.soft(header.y + header.height - box.y - box.height).toBeGreaterThanOrEqual(12);
        expect.soft(box.x).toBeGreaterThanOrEqual(0);
        expect.soft(box.x + box.width).toBeLessThanOrEqual(width);
        // A wrapped label is fine. Two controls may not occupy the same space.
        for (const other of boxes.slice(index + 1)) {
          const gap = Math.max(other.x - box.x - box.width, box.x - other.x - other.width,
            other.y - box.y - box.height, box.y - other.y - other.height);
          expect.soft(gap).toBeGreaterThanOrEqual(8);
        }
      }

      // Native fieldset borders bisect legends. Measure the visible rule and the text separately.
      const spacing = await roles.evaluate(fieldset => {
        const legend = fieldset.querySelector("legend")!;
        const rule = legend.getBoundingClientRect();
        const text = document.createRange();
        text.selectNodeContents(legend);
        const first = fieldset.querySelector("button, input")!.getBoundingClientRect();
        const style = getComputedStyle(legend);
        return {
          fieldsetBorder: getComputedStyle(fieldset).borderTopWidth,
          ruleWidth: rule.width, groupWidth: fieldset.getBoundingClientRect().width,
          line: style.borderTopWidth, style: style.borderTopStyle,
          above: text.getBoundingClientRect().top - rule.top - parseFloat(style.borderTopWidth),
          below: first.top - rule.bottom,
        };
      });
      expect.soft(spacing).toMatchObject({ fieldsetBorder: "0px", ruleWidth: spacing.groupWidth, line: "1px", style: "solid" });
      expect.soft(spacing.above).toBeGreaterThanOrEqual(20);
      expect.soft(spacing.below).toBeGreaterThanOrEqual(20);

      await language.tap();
      await expect(page.getByRole("listbox", { name: actions.language })).toBeVisible();
      await page.keyboard.press("Escape");
      await expect(language).toBeFocused();
      await page.keyboard.press("Tab");
      await expect(toggle).toBeFocused();
      await toggle.tap();
      await expectVariant(page, locale, theme === "dark" ? "light" : "dark");
      await toggle.tap();
      await expectVariant(page, locale, theme);
      const target = roles.getByRole("combobox", { name: t.roleManagement.target, exact: true });
      await target.tap();
      await page.getByRole("option", { name: roleTarget.email, exact: true }).tap();
      await expect(target).toBeFocused();
      await page.keyboard.press("Tab");
      const id = roles.getByRole("textbox", { name: t.roleManagement.operatorID });
      await expect(id).toBeFocused();
      await expect(id).toHaveValue(roleTarget.id);
      await expectNoHorizontalOverflow(page);
      expect(submittedActions).toEqual([]);
    });
  }
});

for (const locale of ["ko", "en", "ja"] as const) for (const theme of ["dark", "light"]) for (const [width, height] of [[390, 844], [1280, 900]]) {
  test(`mock operator screens ${locale} ${theme} ${width}x${height}`, async ({ page }) => {
    const t = { ko, en, ja }[locale];
    const mobile = width === 390;
    const heading = (name: string) => page.getByRole("heading", { name, exact: true });
    await page.setViewportSize({ width, height });
    await page.emulateMedia({ reducedMotion: "reduce" });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    const { submittedActions } = await mockOperator(page, { role: "superadmin", actionStatuses: [404, 409, 200, 503] });

    async function openMenu(name: string) {
      if (!mobile) return page.getByRole("navigation", { name: t.eyebrow }).getByRole("link", { name, exact: true }).click();
      await page.getByRole("combobox", { name: t.eyebrow }).click();
      await expect(page.getByRole("listbox").getByRole("option")).toHaveText(consoleMenus(t));
      await page.getByRole("option", { name, exact: true }).click();
    }

    await withAuthenticator(page, async () => {
      await page.goto(`${origin}/${locale}/operator-recovery`);
      await expect(page.locator("html")).toHaveAttribute("data-theme", theme);
      await expect(page.locator("html")).toHaveAttribute("lang", locale);
      await expectScreen(page, heading(t.recoveryTitle));

      await page.goto(`${origin}/${locale}/operator-invitation#token=${invitationToken}`);
      await page.getByRole("button", { name: t.enrollment.verify }).click();
      await expect(page.getByRole("textbox", { name: t.enrollment.name })).toBeVisible();
      await expectScreen(page, heading(t.enrollment.title));

      await page.goto(`${origin}/${locale}/operator-login`);
      await expectScreen(page, heading(t.title));
      await seedPasskey(page);
      await page.getByRole("button", { name: t.submit, exact: true }).click();
      await expect(page.getByText(account.email)).toBeVisible();
      if (!mobile) await expect(page.getByRole("navigation", { name: t.eyebrow }).getByRole("link")).toHaveText(consoleMenus(t));
      await expectScreen(page, heading(t.identityTitle));

      await openMenu(t.audit.title);
      await expect(page.getByRole("cell", { name: roleTarget.id })).toBeAttached();
      await expect(page.getByRole("button", { name: t.audit.download, exact: true })).toBeVisible();
      await expectScreen(page, heading(t.audit.title));

      await openMenu(t.payment.title);
      const payment = page.locator("#operator-payment");
      await payment.getByLabel(t.payment.attempt).fill(attemptID);
      await payment.getByRole("button", { name: t.payment.lookup, exact: true }).click();
      await payment.getByLabel(t.payment.closeReason).fill("Fixture review");
      for (const result of [t.payment.notFound, t.payment.conflict]) {
        await payment.getByRole("button", { name: t.payment.close, exact: true }).click();
        await expect(payment.getByRole("alert")).toHaveText(result);
        await expect(payment.getByText(operationID)).toBeVisible();
        await expectScreen(page, heading(t.payment.title));
      }

      await openMenu(t.releaseQuarantine.title);
      const quarantine = page.locator("#operator-quarantine");
      for (const field of ["scope", "name", "version"] as const) {
        await quarantine.getByLabel(t.releaseQuarantine[field], { exact: true }).fill(release[field]);
      }
      await quarantine.getByRole("button", { name: t.releaseQuarantine.lookup, exact: true }).click();
      await quarantine.getByLabel(t.releaseQuarantine.reason).fill("Fixture review");
      await quarantine.getByRole("button", { name: t.releaseQuarantine.quarantine, exact: true }).click();
      await expect(quarantine.getByRole("status")).toHaveText(t.releaseQuarantine.saved);
      await expectScreen(page, heading(t.releaseQuarantine.title));

      await openMenu(t.policy);
      const roles = page.getByRole("group", { name: t.roleManagement.title });
      const role = roles.getByRole("combobox", { name: t.roleManagement.role, exact: true });
      await roles.getByRole("textbox", { name: t.roleManagement.operatorID }).fill(roleTarget.id);
      await page.keyboard.press("Tab");
      await expect(role).toBeFocused();
      expect.soft(await role.evaluate(node => getComputedStyle(node).outlineStyle)).not.toBe("none");
      await page.keyboard.press("Enter");
      const list = page.getByRole("listbox", { name: t.roleManagement.role });
      await expect(mobile ? list : role).toBeFocused();
      const surface = page.locator(".sr-select-popup, .sr-select-sheet");
      expect.soft(await surface.evaluate(node => {
        const { animationName, transitionDuration } = getComputedStyle(node);
        return { animationName, transitionDuration };
      })).toEqual({ animationName: "none", transitionDuration: "0s" });
      await page.keyboard.press("Home");
      await page.keyboard.press("ArrowDown");
      await page.keyboard.press("Enter");
      await expect(role).toBeFocused();
      await expect(role).toHaveText(t.roles.operator);
      await page.keyboard.press("Enter");
      await page.keyboard.press("End");
      await page.keyboard.press("Escape");
      await expect(list).toHaveCount(0);
      await expect(role).toBeFocused();
      await expect(role).toHaveText(t.roles.operator);
      await page.keyboard.press("Tab");
      await expect(roles.getByRole("textbox", { name: t.roleManagement.reason })).toBeFocused();
      await page.keyboard.type("Fixture review");
      await roles.getByRole("button", { name: t.roleManagement.grant, exact: true }).click();
      await expect(roles.getByRole("alert")).toHaveText(t.roleManagement.failed);
      await expect(roles.getByText(t.roleManagement.updated)).toHaveCount(0);
      await expectScreen(page, heading(t.policy));
    });
    // Each click submits once; a rejected or unknown result is never resent.
    expect(submittedActions).toEqual(["closePaymentCancellation", "closePaymentCancellation", "quarantineRelease", "grantRole"]);
  });
}

for (const { locale, theme, width, height } of screenCases) {
  test(`audit export receipt ${locale} ${theme} ${width}x${height}`, async ({ page }, info) => {
    const t = operatorCopy(locale);
    await page.setViewportSize({ width, height });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    const { submittedActions } = await mockOperator(page, { signedIn: true, role: "superadmin", actionStatuses: [200] });
    await withAuthenticator(page, async () => {
      await page.goto(`${origin}/${locale}/operator#operator-audit`);
      await seedPasskey(page);
      const audit = page.locator("#operator-audit");
      await audit.getByLabel(t.audit.exportReason).fill("Fixture audit review");
      const download = page.waitForEvent("download");
      await audit.getByRole("button", { name: t.audit.download, exact: true }).click();
      const file = await download;
      expect(file.suggestedFilename()).toBe(`operator-audit-${operationID}.json`);
      expect(await file.failure()).toBeNull();
      await expect(audit.getByRole("status")).toContainText(operationID);
      await expect(audit.getByRole("status")).not.toContainText("Fixture audit review");
      await expect(audit.getByLabel(t.audit.exportReason)).toHaveValue("");
      await expectScreen(page, audit.getByRole("heading", { name: t.audit.title, exact: true }));
      await page.screenshot({ path: info.outputPath("audit-export-receipt.png"), fullPage: true });
      expect(submittedActions).toEqual(["exportAudit"]);
    });
  });
}
