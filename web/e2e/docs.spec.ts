import { expect, test } from "@playwright/test";
import { DOC_SECTION_IDS, DOC_TOPICS } from "../lib/docs";

for (const locale of ["ko", "en", "ja"]) {
  for (const width of [390, 1280]) {
    test(`documentation navigation and stable fragments ${locale} ${width}`, async ({ page }) => {
      await page.setViewportSize({ width, height: 900 });
      await page.goto(`/${locale}`);
      const entry = page.locator(width === 390 ? "footer" : "header");
      await entry.locator(`a[href="/${locale}/docs"]`).click();
      await expect(page).toHaveURL(new RegExp(`/${locale}/docs$`));
      await expect(page.locator("main h1")).toBeVisible();
      for (const topic of DOC_TOPICS) {
        await expect(page.locator(`main a[href="/${locale}/docs/${topic}"]`)).toBeVisible();
      }
      await page.locator(`main a[href="/${locale}/docs/quickstart"]`).click();
      await expect(page).toHaveURL(new RegExp(`/${locale}/docs/quickstart$`));
      if (width === 390) {
        const disclosure = page.locator("details");
        await disclosure.locator("summary").click();
        await expect(disclosure).toHaveAttribute("open", "");
        await disclosure.locator(`a[href="/${locale}/docs/api"]`).click();
        await expect(page).toHaveURL(new RegExp(`/${locale}/docs/api$`));
        await expect(disclosure).not.toHaveAttribute("open", "");
      }
      for (const topic of DOC_TOPICS) {
        const fragment = DOC_SECTION_IDS[topic][0];
        await page.goto(`/${locale}/docs/${topic}#${fragment}`);
        for (const id of DOC_SECTION_IDS[topic]) {
          const heading = page.locator(`h2[id="${id}"]`);
          await expect(heading).toBeVisible();
          await expect(heading.locator("a")).toHaveAttribute("href", `#${id}`);
        }
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
      }
      await page.goto(`/${locale}/docs/setup#developer-tools`);
      await expect(page.locator("#developer-tools")).toBeVisible();
      await page.goto(`/${locale}/docs`);
      await page.goBack();
      await expect(page).toHaveURL(new RegExp(`/${locale}/docs/setup#developer-tools$`));
    });
  }
}

for (const locale of ["ko", "en", "ja"]) {
  for (const theme of ["dark", "light"]) {
    test(`documentation search ${locale} ${theme}`, async ({ page }) => {
      await page.setViewportSize({ width: 390, height: 900 });
      await page.addInitScript(value => localStorage.setItem("theme", value), theme);
      await page.goto(`/${locale}/docs`);
      const input = page.getByRole("searchbox");
      await expect(input).toBeVisible();
      await expect(page.locator("#docs-results")).toHaveCount(0);
      await input.fill("no-such-document-query");
      await input.press("Enter");
      await expect(page.locator("section[aria-labelledby=docs-results] p")).toBeVisible();
      await input.fill("swift package-registry");
      await input.press("Enter");
      const url = `/${locale}/docs/quickstart#configure-registry`;
      const result = page.locator(`section[aria-labelledby=docs-results] a[href="${url}"]`);
      await expect(result).toBeVisible();
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
      await result.focus();
      await page.keyboard.press("Enter");
      await expect(page).toHaveURL(new RegExp(url + "$"));
      await page.reload();
      await expect(page.locator("#configure-registry")).toBeVisible();
    });
  }
}
