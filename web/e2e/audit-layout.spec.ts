import { test, expect } from "@playwright/test";

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 768, 1280]) {
  test(`audit actor and timestamp remain separate ${locale} ${theme} ${width}`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.context().addCookies([{ name: "swr_session", value: "e2e-packages-signing-audit-layout-578", domain: "127.0.0.1", path: "/" }]);
    await page.goto(`/${locale}/audit`); await page.evaluate(() => document.fonts.ready);
    const actor = page.getByRole("main").getByText("synthetic@example.com", { exact: true }); await expect(actor).toBeVisible();
    const overlaps = await actor.evaluate(element => {
      const date = element.closest("li")!.querySelector(":scope > span")!;
      const rects = (node: Element) => { const range = document.createRange(); range.selectNodeContents(node); return [...range.getClientRects()]; };
      return rects(element).flatMap(a => rects(date).filter(b => Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 && Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 1)
        .map(b => ({ actor: a.toJSON(), timestamp: b.toJSON() })));
    });
    expect(overlaps).toEqual([]);
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    await page.screenshot({ path: info.outputPath("audit-row.png"), fullPage: false, animations: "disabled" });
  });
}
