import { test, expect } from "@playwright/test";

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
