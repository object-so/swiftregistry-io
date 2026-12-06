import { expect, test } from "@playwright/test";
import { readFileSync } from "node:fs";
import type { Dictionary } from "../lib/i18n";

const outcomes = [
  { name: "canceled", state: "canceled" },
  { name: "email-unverified", state: "failed" },
  { name: "email-conflict", state: "failed" },
  { name: "expired", state: "failed" },
  { name: "signup-closed", state: "failed" },
] as const;

// The fixture supplies the production callback's public outcome, not a live provider session.
for (const locale of ["ko", "en", "ja"] as const) {
  const dictionary: Dictionary = JSON.parse(readFileSync(new URL("../messages/" + locale + ".json", import.meta.url), "utf8"));
  const copy = dictionary.auth.social;
  for (const { name, state } of outcomes) {
    test(locale + ": " + name + " callback can be dismissed without automatic sign-in", async ({ page, baseURL }) => {
      const login = new URL("/" + locale + "/login", baseURL);
      const callback = new URL("/api/auth/social/github/callback", baseURL);
      const marker = "synthetic-callback-detail";
      callback.searchParams.set("fixture", marker);
      const destination = new URL(login);
      destination.searchParams.set("social", state);
      let startRequests = 0;

      await page.route(callback.toString(), route => route.fulfill({
        status: 302,
        headers: { location: destination.toString() },
        body: marker,
      }));
      await page.route("**/api/auth/social/providers", route => route.fulfill({ json: { providers: ["github"] } }));
      await page.route("**/api/auth/social/github/start", route => {
        startRequests++;
        return route.abort();
      });

      await page.goto(callback.toString());
      const main = page.getByRole("main");
      const notice = main.getByText(copy[state], { exact: true });
      const github = main.getByRole("button", { name: copy.continueWith.replace("{provider}", "GitHub"), exact: true });
      await expect(page).toHaveURL(destination.toString());
      await expect(notice).toBeVisible();
      await expect(main.locator('input[type="password"]')).toBeEnabled();
      await expect(main.getByText(marker)).toHaveCount(0);
      await expect(github).toBeEnabled();

      await main.getByRole("button", { name: copy.retry, exact: true }).click();
      await expect(page).toHaveURL(login.toString());
      await expect(notice).toHaveCount(0);
      await page.reload();
      await expect(page).toHaveURL(login.toString());
      await expect(notice).toHaveCount(0);
      await expect(github).toBeEnabled();
      expect(startRequests).toBe(0);
    });
  }
}
