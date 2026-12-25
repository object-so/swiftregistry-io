import { test as base, expect, type Request } from "@playwright/test";
import { registryFixture } from "./registry-fixture.mjs";

export async function expectAnonymousRegistryRequest(request: Request) {
  const headers = await request.allHeaders();
  expect(headers.cookie).toBeUndefined();
  expect(headers.authorization).toBeUndefined();
}

export const test = base.extend({
  page: async ({ page }, use) => {
    await page.context().addCookies([{ name: "registry_fixture", value: "synthetic-only", domain: "registry.example.test", path: "/", secure: true, sameSite: "None" }]);
    await page.route("https://registry.example.test/**", async route => {
      const request = route.request();
      await expectAnonymousRegistryRequest(request);
      expect(request.method()).toBe("GET");
      const response = registryFixture(new URL(request.url()).pathname);
      await route.fulfill({ status: response.status, headers: {
        ...response.headers,
        "Access-Control-Allow-Origin": `http://127.0.0.1:${process.env.E2E_PORT ?? 3100}`,
        "Access-Control-Expose-Headers": "Content-Version, Retry-After",
      }, body: typeof response.body === "string" ? response.body : JSON.stringify(response.body) });
    });
    await use(page);
  },
});
export { expect };
