import { test, expect } from "@playwright/test";

const paths = ["", "/product", "/enterprise", "/pricing", "/trust", "/deployment", "/use-cases", "/jfrog", "/contact-sales", "/faq", "/status", "/docs/basics", "/docs/quickstart", "/docs/setup", "/docs/xcode", "/docs/ci", "/docs/migration", "/docs/api", "/docs/troubleshooting", "/legal/terms", "/legal/privacy", "/legal/refund"];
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
  expect(xml).not.toContain("/ko/docs</loc>");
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
      const ctas = page.locator("a.bg-accent,button.bg-accent");
      for (const cta of await ctas.all()) {
        if (!await cta.isVisible() || !await cta.isEnabled()) continue;
        for (const state of ["normal", "hover", "focus"]) {
          if (state === "hover") await cta.hover();
          if (state === "focus") await cta.focus();
          const contrast = await cta.evaluate(element => {
            const luminance = (color: string) => {
              const channels = color.match(/[\d.]+/g)!.slice(0, 3).map(Number).map(value => {
                const channel = value / 255;
                return channel <= .04045 ? channel / 12.92 : ((channel + .055) / 1.055) ** 2.4;
              });
              return channels[0] * .2126 + channels[1] * .7152 + channels[2] * .0722;
            };
            const style = getComputedStyle(element);
            const foreground = luminance(style.color), background = luminance(style.backgroundColor);
            return (Math.max(foreground, background) + .05) / (Math.min(foreground, background) + .05);
          });
          expect(contrast, `${path} ${state} ${await cta.innerText()}`).toBeGreaterThanOrEqual(4.5);
        }
      }
      await page.screenshot({ path: info.outputPath(`${path.replaceAll("/", "-") || "home"}.png`), fullPage: true });
    }
    await expect(page.getByRole("main")).not.toContainText(/minutes|数分|몇 분/);
  });
}


test("demo catalogue and search results remain out of the search index", async ({ request }) => {
  for (const locale of ["ko", "en", "ja"]) for (const query of ["", "?q=swift&page=2"]) {
    const html = await (await request.get(`/${locale}/packages${query}`)).text();
    expect(html).toContain('name="robots" content="noindex, follow"');
    expect(html).not.toContain('rel="alternate"');
  }
});
