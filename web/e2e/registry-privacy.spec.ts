import { test, expect } from "@playwright/test";
import { expectAnonymousRegistryRequest } from "./public-registry";

for (const kind of ["cookie", "authorization"] as const) test(`registry privacy detector rejects actual ${kind}`, async ({ page, context }) => {
  if (kind === "cookie") await context.addCookies([{ name: "registry_fixture", value: "synthetic-only", domain: "registry.example.test", path: "/", secure: true, sameSite: "None" }]);
  let checked = false;
  let rejected = false;
  await page.route("https://registry.example.test/**", async route => {
    if (new URL(route.request().url()).pathname === "/control") {
      await route.fulfill({ contentType: "text/html", body: "<html><body>synthetic privacy control</body></html>" });
      return;
    }
    const headers = await route.request().allHeaders();
    expect(headers[kind]).toContain(kind === "cookie" ? "registry_fixture=synthetic-only" : "Bearer synthetic-only");
    try { await expectAnonymousRegistryRequest(route.request()); } catch { rejected = true; }
    checked = true;
    await route.fulfill({ contentType: "application/json", body: "{}" });
  });
  await page.goto("https://registry.example.test/control");
  await page.evaluate(async kind => {
    await fetch("/check", { credentials: "include", headers: kind === "authorization" ? { Authorization: "Bearer synthetic-only" } : {} });
  }, kind);
  expect(checked).toBe(true);
  expect(rejected).toBe(true);
});
