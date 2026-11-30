import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import type { Dictionary } from "../lib/i18n";
import { catalogCases } from "./catalog-cases";

for (const locale of ["ko", "en", "ja"]) for (const javaScriptEnabled of [true, false]) {
  const t: Dictionary = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
  test.describe(`${locale} JavaScript=${javaScriptEnabled}`, () => {
    test.use({ javaScriptEnabled });
    for (const fixture of catalogCases) test(fixture.id, async ({ page }) => {
      const methods: string[] = []; page.on("request", request => methods.push(request.method()));
      const response = await page.goto(`/${locale}/packages${fixture.query ? "?" + fixture.query : ""}`);
      expect(response?.status()).toBe(200);
      const main = page.getByRole("main");
      await expect(main.getByRole("heading", { level: 1 })).toHaveText(t.packages.title);
      await expect(main.getByText(t.packages.mockNotice, { exact: true })).toHaveCount(0);
      await expect(main.getByRole("searchbox")).toHaveValue(fixture.input);
      await expect(main.locator("h2")).toHaveText([...fixture.expected]);
      if (!fixture.expected.length) await expect(main.getByText(t.packages.empty, { exact: true })).toBeVisible();
      await expect(main).not.toContainText("사내 디자인 토큰");
      await expect(main.locator("svg[onload]")).toHaveCount(0);
      expect(methods.every(method => method === "GET")).toBe(true);
    });
    test("CAT-HISTORY GET submit, reload, shared URL, back and forward", async ({ page, context }) => {
      await page.goto(`/${locale}/packages?q=LinkedList&page=999`);
      const field = page.getByRole("main").getByRole("searchbox");
      await field.fill("NetworkKit"); await field.press("Enter");
      await expect(page).toHaveURL(new RegExp(`/${locale}/packages\\?q=NetworkKit$`));
      await expect(page.locator("main h2")).toHaveText(["acme.networkkit"]);
      const shared = await context.newPage(); await shared.goto(page.url());
      await expect(shared.locator("main h2")).toHaveText(["acme.networkkit"]); await shared.close();
      await page.reload(); await expect(field).toHaveValue("NetworkKit");
      await page.goBack(); await expect(page).toHaveURL(new RegExp(`/${locale}/packages\\?q=LinkedList&page=999$`));
      await expect(page.locator("main h2")).toHaveText(["mona.linkedlist"]);
      await page.goForward(); await expect(page.locator("main h2")).toHaveText(["acme.networkkit"]);
    });
  });
}

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 768, 1280]) {
  test(`CAT-LAYOUT ${locale} ${theme} ${width}: approved spacing and readable controls`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.goto(`/${locale}/packages`); await page.evaluate(() => document.fonts.ready);
    const main = page.getByRole("main");
    expect(await main.locator("h1").evaluate(node => getComputedStyle(node).fontSize)).toBe("32px");
    const cards = main.locator("ul > li > a"); await expect(cards).toHaveCount(3);
    expect(await cards.first().evaluate(node => getComputedStyle(node).padding)).toBe("24px");
    expect(await cards.first().evaluate(node => getComputedStyle(node.parentElement!.parentElement!).gap)).toBe("14px");
    await expect(main.locator("form svg")).toHaveAttribute("aria-hidden", "true");
    await main.getByRole("searchbox").focus(); await expect(main.getByRole("searchbox")).toBeFocused();
    await expect(main.getByRole("searchbox")).toHaveCSS("outline-style", "solid");
    await expect(main.getByRole("searchbox")).toHaveCSS("outline-width", "2px");
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    await page.screenshot({ path: info.outputPath("catalog.png"), animations: "disabled", fullPage: true });
  });
}
