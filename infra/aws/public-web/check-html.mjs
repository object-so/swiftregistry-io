// Browser checks for the packaged S3 tree. No network requests leave the browser.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { join, resolve } from "node:path";
import { documents } from "./routes.mjs";

const [web, output] = process.argv.slice(2);
if (!web || !output) throw Error("Usage: node check-html.mjs WEB PREPARED_DIRECTORY");
const { chromium } = createRequire(resolve(web, "package.json"))("@playwright/test");
const { files } = JSON.parse(readFileSync(join(output, "manifest.json"), "utf8"));
const objects = new Map(files.map(item => [item.key, item.type]));
assert.deepEqual([...objects.keys()].filter(key => key.startsWith("html/")).sort(),
  documents.map(path => "html" + path + ".html").sort());
for (const key of objects.keys()) {
  assert.match(key, /^(html\/(ko|en|ja)(\/[a-z-]+)*\.html|_next\/static\/[\w/-]+\.(js|css)|fonts\/[\w-]+\.woff2|brand\/[\w-]+\.png)$/);
}

const copy = Object.fromEntries(["ko", "en", "ja"].map(language =>
  [language, JSON.parse(readFileSync(join(web, "messages", language + ".json"), "utf8"))]));
function expected(path) {
  const t = copy[path.slice(1, 3)];
  const slug = path.slice(4);
  if (slug.startsWith("docs/")) {
    const topic = t[slug.slice(5)];
    return [topic.title, topic.sub];
  }
  return {
    "": [t.home.title1 + t.home.title2, t.tagline],
    "contact-sales": [t.contactSales.csTitle, t.contactSales.csSub],
    deployment: [t.deployment.depTitle, t.deployment.depSub],
    enterprise: [t.enterprise.heroTitle, t.enterprise.heroSub],
    faq: [t.faq.title, t.tagline],
    jfrog: [t.jfrog.jfTitle, t.jfrog.jfRoadmapNote + " " + t.jfrog.jfSub],
    pricing: [t.pricing.title, t.pricing.sub],
    product: [t.product.prodTitle, t.product.prodSub],
    sponsor: [t.sponsorship.title, t.sponsorship.body],
    trust: [t.trust.trustTitle, t.trust.trustSub],
    "use-cases": [t.useCases.ucTitle, t.useCases.ucSub],
  }[slug];
}

const browser = await chromium.launch();
try {
  const page = await browser.newPage({ javaScriptEnabled: false, serviceWorkers: "block" });
  const origin = "https://swiftregistry.io";
  const missing = [];
  await page.route("**/*", async route => {
    const url = new URL(route.request().url());
    const key = documents.includes(url.pathname) ? "html" + url.pathname + ".html" : url.pathname.slice(1);
    if (url.origin !== origin || !objects.has(key)) {
      missing.push(url.pathname);
      return route.abort();
    }
    await route.fulfill({ path: join(output, "objects", key), contentType: objects.get(key) });
  });
  for (const path of documents) {
    const response = await page.goto(origin + path);
    assert.equal(response.status(), 200, path);
    assert.equal(await page.locator("html").getAttribute("lang"), path.slice(1, 3));
    assert.ok(await page.locator("main h1").isVisible(), path);
    assert.ok((await page.locator("main").innerText()).trim().length > 40, path);
    const [heading, description] = expected(path);
    const title = path.length === 3 ? copy[path.slice(1)].wordmark : heading + " — Swift Registry";
    assert.ok(heading && description && title, path);
    assert.equal(await page.locator("main h1").textContent(), heading, path);
    assert.equal(await page.title(), title, path);
    assert.equal(await page.locator('meta[name="description"]').getAttribute("content"), description, path);
    assert.equal(await page.locator('meta[property="og:url"]').getAttribute("content"), origin + path);
    assert.equal(await page.locator('meta[property="og:title"]').getAttribute("content"), title);
    for (const src of await page.locator("script[src]").evaluateAll(nodes => nodes.map(node => node.getAttribute("src")))) {
      assert.ok(src.startsWith("/_next/static/") && objects.has(src.slice(1)), src);
    }
    assert.equal(await page.locator('link[rel="canonical"]').getAttribute("href"), origin + path);
    for (const lang of ["ko", "en", "ja"]) {
      assert.equal(await page.locator('link[hreflang="' + lang + '"]').getAttribute("href"), origin + "/" + lang + path.slice(3));
    }
    assert.deepEqual(missing, []);
  }
  console.log(documents.length + " public documents with JavaScript disabled");
} finally {
  await browser.close();
}
