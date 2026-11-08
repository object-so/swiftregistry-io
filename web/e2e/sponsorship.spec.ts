import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";

for (const locale of ["ko", "en", "ja"]) {
  test(`${locale}: sponsorship is an informational page without payment or funding claims`, async ({ request }) => {
    const response = await request.get(`/${locale}/sponsor`);
    expect(response.status()).toBe(200);
    const t = JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8")).sponsorship;
    const html = await response.text();
    expect(html).toContain('name="robots" content="noindex, follow"');
    expect(html).toContain(`href="/${locale}/sponsor"`);
    const main = html.match(/<main\b[^>]*>[\s\S]*?<\/main>/)?.[0];
    expect(main).toBeDefined();
    expect(main).toContain(t.title);
    expect(main).toContain(t.status);
    expect(main).toContain(t.body);
    expect(main).toContain(t.help);
    expect(main).toContain(`href="/${locale}/contact-sales"`);
    expect(main).not.toMatch(/<(form|input|button)(\s|>)/);
    expect(main).not.toMatch(/[$₩¥]\s*[0-9]/);
    const sitemap = await (await request.get("/sitemap.xml")).text();
    expect(sitemap).not.toContain(`/${locale}/sponsor</loc>`);
  });
}
