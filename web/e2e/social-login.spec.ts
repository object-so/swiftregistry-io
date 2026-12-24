import { test, expect } from "@playwright/test";
import { expectScreen, expectVariant, messages, screenCases, useScreen } from "./screen";

// Provider responses are fixtures; these checks do not prove external OAuth authentication.
for (const locale of ["ko", "en", "ja"]) {
  for (const width of [390, 768, 1440]) {
    test(`${locale} ${width}: configured social providers preserve login layout`, async ({ page }) => {
      await page.setViewportSize({ width, height: 1000 });
      let providers: string[] = [];
      await page.route("**/api/auth/social/providers", route => route.fulfill({ json: { providers } }));
      for (const configured of [[], ["github"], ["github", "google"]]) {
        providers = configured;
        await page.goto(`/${locale}/login`);
        const github = page.getByRole("button").filter({ hasText: /^GitHub$/ });
        const google = page.getByRole("button").filter({ hasText: /^Google$/ });
        await expect(github).toHaveCount(configured.includes("github") ? 1 : 0);
        await expect(google).toHaveCount(configured.includes("google") ? 1 : 0);
        if (configured.length === 2) {
          const a = await github.boundingBox(), b = await google.boundingBox();
          expect(a).not.toBeNull(); expect(b).not.toBeNull();
          expect(a!.height).toBe(44);
          expect(b!.height).toBe(44);
          expect(Math.abs(a!.y - b!.y)).toBeLessThan(1);
          expect(b!.x - a!.x - a!.width).toBeCloseTo(10, 0);
        }
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
      }
    });
  }
}

test("unsafe social authorization response leaves the user on login and permits retry", async ({ page }) => {
  await page.route("**/api/auth/social/providers", route => route.fulfill({ json: { providers: ["github"] } }));
  await page.route("**/api/auth/social/github/start", route => route.fulfill({ json: { authorizationURL: "https://unexpected.invalid/login" } }));
  await page.goto("/ko/login");
  const github = page.getByRole("button", { name: "GitHub 계정으로 로그인", exact: true });
  await github.click();
  await expect(page.getByRole("main").getByRole("alert")).toContainText("소셜 로그인을 완료하지 못했습니다");
  await expect(github).toBeEnabled();
  await expect(page).toHaveURL(/\/ko\/login$/);
});

const outageNotices = {
  ko: ["소셜 로그인 정보를 불러오지 못했습니다.", "소셜 로그인을 완료하지 못했습니다."],
  en: ["Social login could not be loaded.", "Social login could not be completed."],
  ja: ["ソーシャルログインを読み込めませんでした。", "ソーシャルログインを完了できませんでした。"],
} as const;

for (const locale of ["ko", "en", "ja"] as const) {
  test(`${locale}: social provider outage leaves another login method and permits recovery`, async ({ page, baseURL }) => {
    const [loadNotice, startNotice] = outageNotices[locale];
    const privateDetail = "synthetic upstream diagnostic";
    const failure = { status: 503, json: { detail: privateDetail } };
    const login = new URL(`/${locale}/login`, baseURL).toString();
    const authorization = new URL("https://github.com/login/oauth/authorize");
    authorization.search = new URLSearchParams({
      client_id: "fixture-client",
      redirect_uri: new URL("/api/auth/social/github/callback", baseURL).toString(),
      response_type: "code",
      scope: "read:user user:email",
      state: "fixture-state",
      code_challenge: "A".repeat(43),
      code_challenge_method: "S256",
    }).toString();
    let providersAvailable = false;
    let startRequests = 0;
    await page.route(/^https:\/\//, route => route.abort());
    await page.route(authorization.toString(), route => route.fulfill({ body: "Fixture authorization" }));
    await page.route("**/api/auth/social/providers", route => route.fulfill(providersAvailable
      ? { json: { providers: ["github"] } }
      : failure));
    await page.route("**/api/auth/social/github/start", route => {
      startRequests++;
      return route.fulfill(startRequests === 1 ? failure : { json: { authorizationURL: authorization.toString() } });
    });

    await page.goto(login);
    const main = page.getByRole("main");
    const github = main.getByRole("button").filter({ hasText: /^GitHub$/ });
    await expect(main.getByText(loadNotice, { exact: false })).toBeVisible();
    await expect(main.locator('input[type="password"]')).toBeEnabled();
    await expect(github).toHaveCount(0);
    await expect(main.getByText(privateDetail)).toHaveCount(0);
    await expect(page).toHaveURL(login);

    providersAvailable = true;
    await page.reload();
    await github.click();
    await expect(main.getByRole("alert")).toContainText(startNotice);
    await expect(main.locator('input[type="password"]')).toBeEnabled();
    await expect(main.getByText(privateDetail)).toHaveCount(0);
    await expect(page).toHaveURL(login);
    await expect(github).toBeEnabled();
    expect(startRequests).toBe(1);

    await github.click();
    await expect(page).toHaveURL(authorization.toString());
    await expect(page.getByText("Fixture authorization")).toBeVisible();
    expect(startRequests).toBe(2);
  });
}

for (const { locale, theme, width, height } of screenCases) {
  test(`mock login screens ${locale} ${theme} ${width}x${height}`, async ({ page }) => {
    const { auth } = messages(locale), t = auth.social;
    const main = page.getByRole("main");
    const heading = page.getByRole("heading", { name: auth.loginTitle, exact: true });
    const provider = (name: string) => main.getByRole("button", { name: t.continueWith.replace("{provider}", name), exact: true });
    let providersAvailable = false;
    await useScreen(page, { theme, width, height });
    await page.route("**/api/auth/capabilities", route => route.fulfill({ json: { passwordReset: true, emailVerification: true } }));
    await page.route("**/api/auth/social/providers", route => route.fulfill(providersAvailable
      ? { json: { providers: ["github", "google"] } } : { status: 503, json: { status: 503 } }));
    await page.route("**/api/auth/social/github/start", route => route.fulfill({ status: 503, json: { status: 503 } }));

    await page.goto(`/${locale}/login`);
    await expectVariant(page, locale, theme);
    await expect(main.getByRole("status")).toHaveText(t.unavailable);
    await expectScreen(page, heading);

    providersAvailable = true;
    await page.reload();
    await expect(provider("Google")).toBeEnabled();
    await expect(main.getByRole("status")).toHaveCount(0);
    await expect(main.getByRole("alert")).toHaveCount(0);
    await expectScreen(page, heading);

    await provider("GitHub").click();
    await expect(main.getByRole("alert")).toHaveText(t.failed);
    await expect(provider("GitHub")).toBeEnabled();
    await expectScreen(page, heading);

    // The server returns "failed" for a blocked sign-up too, so both share this screen.
    for (const [state, role] of [["canceled", "status"], ["failed", "alert"]] as const) {
      await page.goto(`/${locale}/login?social=${state}`);
      await expect(main.getByRole(role).getByText(t[state], { exact: true })).toBeVisible();
      await expect(provider("Google")).toBeEnabled();
      await expectScreen(page, heading);
    }

    await page.goto(`/${locale}/login?social=totp`);
    await expect(main.getByRole("status")).toHaveText(t.mfa);
    await expect(main.getByRole("button", { name: t.otherMethods, exact: true })).toBeEnabled();
    await main.getByLabel(auth.totpCode, { exact: true }).fill("000000");
    await expectScreen(page, heading);
    await main.getByRole("button", { name: auth.login, exact: true }).click();
    await expect(main.getByRole("alert")).toHaveText(t.mfaError);
    await expectScreen(page, heading);
    await main.getByRole("checkbox", { name: auth.recoveryCode, exact: true }).check();
    await expect(main.getByRole("textbox", { name: auth.recoveryCode, exact: true })).toBeVisible();
    await expectScreen(page, heading);
  });
}
