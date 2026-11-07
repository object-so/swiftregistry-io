import { test, expect } from "@playwright/test";
import { fileURLToPath } from "node:url";
import type { ViteDevServer } from "vite";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { resolve } from "node:path";

// One execution-owned fixture server; all cases still receive fresh browser contexts.
test.describe.configure({ mode: "default" });
let server: ViteDevServer;
let origin: string;
let cache: string;
test.beforeAll(async () => {
  const { createServer } = await import("vite");
  const web = fileURLToPath(new URL("..", import.meta.url));
  await mkdir(resolve(web, "../.agent"), { recursive: true });
  cache = await mkdtemp(resolve(web, "../.agent/573-vite-"));
  server = await createServer({ configFile: fileURLToPath(new URL("../vitest.config.ts", import.meta.url)), cacheDir: cache, root: fileURLToPath(new URL("./select-fixture", import.meta.url)),
    publicDir: web + "/public", css: { postcss: web },
    server: { host: "127.0.0.1", port: 0, fs: { allow: [web, cache] } } });
  await server.listen();
  const address = server.httpServer?.address();
  if (!address || typeof address === "string") throw new Error("Fixture server has no owned port");
  origin = `http://127.0.0.1:${address.port}`;
});
test.afterAll(async () => { await server?.close(); if (cache) await rm(cache, { recursive: true }); });

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 768, 1280, 640]) {
  test(`${locale} ${theme} ${width}: keyboard, scroll, form reset and viewport`, async ({ browser }, info) => {
    const context = await browser.newContext({ viewport: { width, height: width === 640 ? 450 : width === 390 ? 844 : 900 }, deviceScaleFactor: width === 640 ? 2 : 1, hasTouch: width <= 640, isMobile: width <= 640 });
    try {
      const page = await context.newPage();
      await page.goto(`${origin}/?locale=${locale}&theme=${theme}`);
      const combo = page.getByRole("combobox"); await expect(combo).toBeVisible();
      await page.evaluate(() => document.fonts.ready);
      if (width <= 640) await combo.tap(); else await combo.click();
      const list = page.getByRole("listbox");
      await expect(list).toBeVisible();
      if (width <= 640) await expect(list).toBeFocused(); else await expect(combo).toBeFocused();
      await page.keyboard.press("End");
      const last = page.getByRole("option").last();
      await writeFile(info.outputPath("active-option-geometry.json"), JSON.stringify(await last.evaluate(element => {
        const scroll = element.closest(".sr-select-sheet") ? element.closest("[role=listbox]")! : element.closest(".sr-select-popup")!;
        return { option: element.getBoundingClientRect().toJSON(), scroll: scroll.getBoundingClientRect().toJSON(), clientHeight: scroll.clientHeight, scrollTop: scroll.scrollTop, scrollHeight: scroll.scrollHeight, viewport: { width: innerWidth, height: innerHeight } };
      })));
      await page.screenshot({ path: info.outputPath("before-visibility-check.png"), fullPage: false });
      await expect.poll(() => last.evaluate(element => {
        const r = element.getBoundingClientRect();
        const scroll = element.closest(".sr-select-sheet") ? element.closest("[role=listbox]")! : element.closest(".sr-select-popup")!;
        const box = scroll.getBoundingClientRect(); const top = box.top + scroll.clientTop;
        return r.top >= 0 && r.bottom <= innerHeight && r.left >= 0 && r.right <= innerWidth && r.top >= top && r.bottom <= top + scroll.clientHeight;
      })).toBe(true);
      await page.screenshot({ path: info.outputPath("open-last.png"), fullPage: false });
      await page.keyboard.press("Home"); await page.keyboard.press("ArrowDown"); await page.keyboard.press("Enter");
      await expect(list).toHaveCount(0); await expect(combo).toBeFocused();
      expect(await page.getByRole("form").evaluate(form => new FormData(form as HTMLFormElement).get("selection"))).toBe("v2");
      await combo.click(); await page.keyboard.press("End"); await page.keyboard.press("Escape");
      expect(await page.getByRole("form").evaluate(form => new FormData(form as HTMLFormElement).get("selection"))).toBe("v2");
      await page.getByRole("button", { name: "Reset", exact: true }).click();
      expect(await page.getByRole("form").evaluate(form => new FormData(form as HTMLFormElement).get("selection"))).toBe("v0");
      if (width <= 640) {
        await combo.tap(); await page.keyboard.press("Shift+Tab");
        expect(await page.getByRole("dialog").evaluate(dialog => dialog.contains(document.activeElement))).toBe(true);
        await page.keyboard.press("Tab"); await page.getByRole("option", { name: /^Beta 2/ }).tap();
        await expect(combo).toBeFocused();
        expect(await page.getByRole("form").evaluate(form => new FormData(form as HTMLFormElement).get("selection"))).toBe("v2");
      }
      expect(await page.locator("select").count()).toBe(0);
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    } finally { await context.close(); }
  });
}

test("short viewport keeps the last option visible", async ({ page }) => {
  await page.setViewportSize({ width: 768, height: 220 }); await page.goto(`${origin}/?mode=short`);
  await page.getByRole("combobox").click(); await page.keyboard.press("End");
  const rect = await page.getByRole("option").last().boundingBox();
  expect(rect!.y).toBeGreaterThanOrEqual(0); expect(rect!.y + rect!.height).toBeLessThanOrEqual(220);
  await page.keyboard.press("Escape");
});

for (const width of [390, 1280]) {
  test(`nested top layer ${width}`, async ({ page }) => {
    await page.setViewportSize({ width, height: 844 }); await page.goto(`${origin}/?mode=nested`);
    await page.getByRole("button", { name: "Open parent" }).click();
    await page.getByRole("combobox").click(); await page.keyboard.press("End");
    await expect(page.getByRole("option").last()).toBeVisible();
    const rect = await page.getByRole("option").last().boundingBox(); expect(rect!.y + rect!.height).toBeLessThanOrEqual(844);
    await page.keyboard.press("Escape"); await expect(page.getByRole("dialog", { name: "Parent", exact: true })).toBeVisible();
    await expect(page.getByRole("combobox")).toBeFocused();
  });
  test(`empty, disabled, async and error ${width}`, async ({ page }) => {
    await page.setViewportSize({ width, height: 844 });
    await page.goto(`${origin}/?mode=empty`); await page.getByRole("combobox").click();
    await expect(page.getByRole("listbox").getByRole("status")).toHaveText("No options available"); await expect(page.getByRole("option")).toHaveCount(0);
    await page.keyboard.press("Escape");
    await page.goto(`${origin}/?mode=disabled`); await expect(page.getByRole("combobox")).toBeDisabled();
    await page.goto(`${origin}/?mode=async`); await page.getByRole("button", { name: "Load options" }).click();
    await expect(page.getByRole("combobox")).toContainText("Alpha 0");
    await page.goto(`${origin}/?mode=error`); await expect(page.getByRole("combobox")).toHaveAttribute("aria-invalid", "true");
    await expect(page.getByRole("combobox")).toHaveAccessibleDescription(/Verify wrapping/);
    expect(await page.getByRole("combobox").evaluate(element => getComputedStyle(element).borderTopColor)).toBe("rgb(250, 82, 82)");
  });
}

for (const width of [390, 768, 1280]) {
  test(`motion preserves immediate close, rapid reopen and reduced preference ${width}`, async ({ page }) => {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.emulateMedia({ reducedMotion: "no-preference" });
    await page.goto(`${origin}/?locale=en&theme=dark`);
    const combo = page.getByRole("combobox");
    await combo.click(); await page.keyboard.press("End"); await page.keyboard.press("Escape");
    await expect(combo).toHaveAttribute("aria-expanded", "false");
    await expect(page.getByRole("listbox")).toHaveCount(0); await expect(combo).toBeFocused();
    await combo.click(); await expect(page.getByRole("listbox")).toBeVisible();
    await page.emulateMedia({ reducedMotion: "reduce" });
    const panel = page.locator(width <= 640 ? ".sr-select-sheet" : ".sr-select-popup");
    expect(await panel.evaluate(element => getComputedStyle(element).animationName)).toBe("none");
    await page.keyboard.press("Escape"); await combo.click();
    await expect(page.getByRole("listbox")).toBeVisible();
    expect(await panel.evaluate(element => getComputedStyle(element).animationName)).toBe("none");
    await page.keyboard.press("Home"); await page.keyboard.press("ArrowDown"); await page.keyboard.press("Enter");
    await expect(combo).toBeFocused();
    expect(await page.getByRole("form").evaluate(form => new FormData(form as HTMLFormElement).get("selection"))).toBe("v2");
  });
}
