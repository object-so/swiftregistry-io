import { test, expect, type Locator, type Page } from "@playwright/test";

async function assertContrastStates(page: Page, cta: Locator, label: string) {
  await page.mouse.move(0, 0);
  for (const state of ["normal", "hover", "focus"]) {
    if (state === "hover") await cta.hover();
    if (state === "focus") { await page.mouse.move(0, 0); await cta.focus(); }
    await cta.evaluate(element => Promise.all(element.getAnimations().map(animation => animation.finished)));
    const contrast = await cta.evaluate(element => {
      const luminance = (color: string) => {
        const channels = color.match(/[\d.]+/g)!.slice(0, 3).map(Number).map(value => {
          const channel = value / 255;
          return channel <= .04045 ? channel / 12.92 : ((channel + .055) / 1.055) ** 2.4;
        });
        return channels[0] * .2126 + channels[1] * .7152 + channels[2] * .0722;
      };
      const style = getComputedStyle(element);
      const background = style.backgroundColor === "rgba(0, 0, 0, 0)"
        ? getComputedStyle(element.closest(".sr-card") ?? document.body).backgroundColor
        : style.backgroundColor;
      const foreground = luminance(style.color), surface = luminance(background);
      return (Math.max(foreground, surface) + .05) / (Math.min(foreground, surface) + .05);
    });
    expect(contrast, `${label} ${state} ${await cta.innerText()}`).toBeGreaterThanOrEqual(4.5);
  }
}

const paths = ["", "/product", "/enterprise", "/pricing", "/trust", "/deployment", "/use-cases", "/jfrog", "/contact-sales", "/faq", "/status", "/docs", "/docs/basics", "/docs/quickstart", "/docs/setup", "/docs/xcode", "/docs/ci", "/docs/migration", "/docs/api", "/docs/troubleshooting", "/legal/terms", "/legal/privacy", "/legal/refund"];
for (const locale of ["ko", "en", "ja"]) {
  test(`${locale}: public canonical, reciprocal languages and sharing metadata`, async ({ request }) => {
    for (const path of paths) {
      const response = await request.get(`/${locale}${path}`);
      expect(response.status(), path).toBe(200);
      const html = await response.text();
      const canonical = `https://swiftregistry.io/${locale}${path}`;
      expect(html, path).toContain(`<link rel="canonical" href="${canonical}"`);
      for (const language of ["ko", "en", "ja"]) {
        expect(html, path).toContain(`<link rel="alternate" hrefLang="${language}" href="https://swiftregistry.io/${language}${path}"`);
      }
      expect(html, path).toContain(`<meta property="og:url" content="${canonical}"`);
      const sharingLocale: Record<string, string> = { ko: "ko_KR", en: "en_US", ja: "ja_JP" };
      expect(html, path).toContain(`<meta property="og:locale" content="${sharingLocale[locale]}"`);
      for (const language of ["ko", "en", "ja"].filter(language => language !== locale)) expect(html, path).toContain(`<meta property="og:locale:alternate" content="${sharingLocale[language]}"`);
      expect(html, path).toContain('name="twitter:card" content="summary"');
      expect(html, path).not.toContain('name="robots" content="noindex');
    }
  });
  test(`${locale}: auth pages are crawlable but not indexable`, async ({ request }) => {
    for (const path of ["login", "signup", "forgot-password", "reset-password", "verify-email"]) {
      const response = await request.get(`/${locale}/${path}`);
      expect(await response.text(), path).toContain('name="robots" content="noindex, nofollow"');
    }
  });
}
test("robots and sitemap serve only canonical published URLs", async ({ request }) => {
  const robots = await request.get("/robots.txt");
  expect(robots.status()).toBe(200);
  expect(await robots.text()).toContain("Sitemap: https://swiftregistry.io/sitemap.xml");
  const sitemap = await request.get("/sitemap.xml");
  expect(sitemap.status()).toBe(200);
  const xml = await sitemap.text();
  expect((xml.match(/<loc>/g) ?? []).length).toBe(paths.length * 3);
  expect(xml).not.toContain("localhost");
  expect(xml).not.toContain("/dashboard");
  expect(xml).not.toContain("/login");
  expect(xml).toContain("/ko/docs</loc>");
  expect(xml).toContain('hreflang="x-default"');
});

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) {
  test(`${locale} ${theme}: CTA contrast and revised copy at 390px`, async ({ page }, info) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    for (const path of ["", "/product", "/use-cases", "/docs/quickstart"]) {
      await page.goto(`/${locale}${path}`);
      await expect(page.locator("html")).toHaveAttribute("lang", locale);
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
      const ctas = page.locator("a.bg-accent,button.bg-accent,main a.text-accent-ink");
      for (const cta of await ctas.all()) {
        if (!await cta.isVisible() || !await cta.isEnabled()) continue;
        await assertContrastStates(page, cta, path);
      }
      await page.screenshot({ path: info.outputPath(`${path.replaceAll("/", "-") || "home"}.png`), fullPage: true });
    }
    await expect(page.getByRole("main")).not.toContainText(/minutes|数分|몇 분/);
    await page.context().addCookies([{ name: "swr_session", value: "e2e-observe-integrate-contrast-576", domain: "127.0.0.1", path: "/" }]);
    await page.goto(`/${locale}/dashboard/security`);
    const links = page.locator("main .sr-card a");
    await expect(links).toHaveCount(2);
    for (const link of await links.all()) await assertContrastStates(page, link, "security text link");
    await page.screenshot({ path: info.outputPath("security-text-links.png"), fullPage: true });
  });
}


test("demo catalogue and search results remain out of the search index", async ({ request }) => {
  for (const locale of ["ko", "en", "ja"]) for (const query of ["", "?q=swift&page=2"]) {
    const html = await (await request.get(`/${locale}/packages${query}`)).text();
    expect(html).toContain('name="robots" content="noindex, follow"');
    expect(html).not.toContain('rel="alternate"');
  }
});

for (const locale of ["ko", "en", "ja"]) for (const theme of ["dark", "light"]) {
  test(`${locale} ${theme}: published legal documents link to each other at 390px`, async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await page.addInitScript(value => localStorage.setItem("theme", value), theme);
    await page.goto(`/${locale}/legal/terms`);
    for (const doc of ["privacy", "refund", "terms"]) {
      const links = page.getByRole("main").getByRole("link");
      await expect(links).toHaveCount(3);
      for (const target of ["terms", "privacy", "refund"]) {
        await expect(page.getByRole("main").locator(`a[href="/${locale}/legal/${target}"]`)).toBeVisible();
      }
      await page.getByRole("main").locator(`a[href="/${locale}/legal/${doc}"]`).click();
      await expect(page).toHaveURL(new RegExp(`/${locale}/legal/${doc}$`));
      await expect(page.getByRole("main").locator('a[aria-current="page"]')).toHaveAttribute("href", `/${locale}/legal/${doc}`);
      await expect(page.getByRole("heading", { level: 1 })).toHaveCount(1);
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
    }
  });
}
