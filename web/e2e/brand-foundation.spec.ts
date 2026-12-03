import { test, expect } from "@playwright/test";

function luminance(color: string) {
  const channels = color.match(/[\d.]+/g)!.slice(0, 3).map(Number).map(value => {
    const channel = value / 255;
    return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  });
  return channels.reduce((sum, channel, index) => sum + channel * [0.2126, 0.7152, 0.0722][index], 0);
}

const signupLabels = { ko: "가입 안내", en: "Sign-up information", ja: "登録案内" } as const;

for (const locale of ["ko", "en", "ja"] as const) {
  for (const colorScheme of ["dark", "light"] as const) {
    for (const width of [390, 1280]) {
      test.describe(`${locale} ${colorScheme} ${width}`, () => {
        test.use({ colorScheme, viewport: { width, height: width === 390 ? 844 : 900 } });

        test("brand assets load and shared styles keep readable, reserved geometry", async ({ page }) => {
          await page.goto(`/${locale}`);
          const symbol = page.locator("header img:visible").first();
          await expect(symbol).toBeVisible();
          await expect(symbol).toHaveAttribute("src", "/brand/swift-registry-symbol.png");
          await expect.poll(() => symbol.evaluate(image => (image as HTMLImageElement).naturalWidth)).toBeGreaterThan(0);
          const bounds = await symbol.boundingBox();
          expect(bounds?.width).toBe(28);
          expect(bounds?.height).toBe(28);

          const cta = page.locator(`header a[href$='/${locale}/signup']`);
          await expect(cta).toHaveText(signupLabels[locale]);
          const homeSignup = page.locator(`main a[href$='/${locale}/signup']`);
          await expect(homeSignup).toHaveText([signupLabels[locale], signupLabels[locale]]);
          const colors = await cta.evaluate(element => {
            const style = getComputedStyle(element);
            return { foreground: style.color, background: style.backgroundColor };
          });
          const foreground = luminance(colors.foreground);
          const background = luminance(colors.background);
          expect((Math.max(foreground, background) + 0.05) / (Math.min(foreground, background) + 0.05)).toBeGreaterThanOrEqual(4.5);
          const card = page.locator(".sr-card").first();
          expect(await card.evaluate(element => getComputedStyle(element).paddingLeft)).toBe(width === 390 ? "16px" : "24px");

          await page.goto(`/${locale}/login`);
          await expect(page.locator("header img")).toBeVisible();
          await expect(page.locator(`main a[href='/${locale}/signup']`)).toHaveText(signupLabels[locale]);
          await page.evaluate(() => document.fonts.ready);
          expect(await page.evaluate(() => document.body.scrollWidth)).toBeLessThanOrEqual(width);
          await page.goto(`/${locale}/signup`);
          await expect(page.locator("form input[type=email]")).toBeVisible();
          expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
        });
      });
    }
  }
}
