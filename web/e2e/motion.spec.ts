import { test, expect } from "@playwright/test";

test.use({ video: "on", trace: "on" });

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) for (const width of [390, 768, 1280]) {
  test(`readable first frame and reduced motion ${locale} ${theme} ${width}`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.goto(`/${locale}`, { waitUntil: "domcontentloaded" });
    const terminal = page.getByTestId("hero-terminal");
    await expect(terminal).toBeVisible();
    expect(await page.locator("h1").evaluate(node => getComputedStyle(node).opacity)).toBe("1");
    expect(await terminal.locator("code").evaluate(node => getComputedStyle(node).opacity)).toBe("1");
    const themeControl = page.locator('header button[aria-pressed]');
    const controlBox = await themeControl.boundingBox();
    expect(controlBox).not.toBeNull();
    await page.mouse.move(controlBox!.x + controlBox!.width / 2, controlBox!.y + controlBox!.height / 2);
    await page.mouse.down();
    await expect.poll(() => themeControl.evaluate(node => getComputedStyle(node).scale)).toBe("0.98");
    await page.mouse.move(0, 0); await page.mouse.up();
    await page.emulateMedia({ reducedMotion: "reduce" });
    expect(await themeControl.evaluate(node => getComputedStyle(node).scale)).toBe("1");
    await expect(page.locator("html")).not.toHaveAttribute("data-hero-motion");
    expect(await terminal.evaluate(node => getComputedStyle(node).animationName)).toBe("none");
    await page.screenshot({ path: info.outputPath("reduced-home.png"), fullPage: true });
    await page.emulateMedia({ reducedMotion: "no-preference" }); await page.reload();
    await expect(page.locator("html")).not.toHaveAttribute("data-hero-motion");
    await page.addInitScript(() => { Object.defineProperty(navigator, "clipboard", { configurable: true, value: { writeText: () => Promise.reject(new Error("denied")) } }); });
    await page.reload(); const copy = page.getByTestId("hero-terminal").getByRole("button");
    await copy.click(); await expect(copy).toHaveAttribute("data-copy-state", "failed");
    expect(await copy.evaluate(node => getComputedStyle(node).opacity)).toBe("1");
  });
}

test("no JavaScript keeps public content and mobile console navigation reachable", async ({ browser, baseURL }) => {
  const context = await browser.newContext({ javaScriptEnabled: false, viewport: { width: 390, height: 844 } });
  try {
    const page = await context.newPage(); await page.goto(baseURL + "/ko");
    await expect(page.locator("h1")).toBeVisible(); await expect(page.getByTestId("hero-terminal").locator("code")).toBeVisible();
    await context.addCookies([{ name: "swr_session", value: "e2e-packages-signing-foundation-575", domain: "127.0.0.1", path: "/" }]);
    await page.goto(baseURL + "/ko/dashboard");
    await expect(page).toHaveURL(url => url.pathname === "/ko/dashboard" && url.searchParams.get("org") === "00000000-0000-0000-0000-0000000000a1");
    await page.locator("noscript details summary").click();
    await expect(page.locator("noscript nav a")).toHaveCount(20);
    await page.locator('noscript a[href="/ko/account?org=00000000-0000-0000-0000-0000000000a1"]').click();
    await expect(page).toHaveURL(url => url.pathname === "/ko/account" && url.searchParams.get("org") === "00000000-0000-0000-0000-0000000000a1");
  } finally { await context.close(); }
});

test("animation API absence preserves navigation and copy", async ({ page }) => {
  await page.addInitScript(() => { Object.defineProperty(Element.prototype, "animate", { configurable: true, value: undefined }); });
  await page.goto("/en");
  await expect(page.locator("h1")).toBeVisible();
  await page.getByTestId("hero-terminal").getByRole("button").click();
  await expect(page.getByTestId("hero-terminal").getByRole("button")).toHaveAttribute("data-copy-state", "copied");
  await page.locator('a[href="/en/docs/quickstart"]').first().click(); await expect(page).toHaveURL(/\/en\/docs\/quickstart$/);
});

test.describe("recorded transitions", () => {
  for (const width of [390, 768, 1280]) test(`hero and menu ${width}`, async ({ page }, info) => {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    await page.goto("/en", { waitUntil: "domcontentloaded" });
    await expect(page.locator("html")).not.toHaveAttribute("data-hero-motion", "intro");
    await page.screenshot({ path: info.outputPath("final-home.png"), fullPage: true });
    const trigger = page.locator('header [role="combobox"]').first();
    await trigger.click(); await expect(trigger).toHaveAttribute("aria-expanded", "true");
    await page.keyboard.press("Escape"); await expect(trigger).toBeFocused();
    await trigger.click(); await page.emulateMedia({ reducedMotion: "reduce" });
    await page.keyboard.press("Escape"); await expect(trigger).toBeFocused();
    await expect(trigger).toHaveAttribute("aria-expanded", "false");
  });
});
