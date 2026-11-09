import { afterEach, describe, expect, it, vi } from "vitest";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";

const request = vi.hoisted(() => ({ host: "app.fixture.invalid", session: "dummy-session" as string | undefined }));
vi.mock("next/headers", () => ({
  cookies: async () => ({ get: () => request.session ? { value: request.session } : undefined }),
  headers: async () => new Headers({ host: request.host, "x-forwarded-host": "attacker.invalid" }),
}));

import { authenticatedGet } from "./session";

describe("SSR management host boundary", () => {
  afterEach(() => { vi.unstubAllEnvs(); vi.unstubAllGlobals(); request.session = "dummy-session"; });

  it("retains the ordinary no-store fetch when no host migration is configured", async () => {
    vi.stubEnv("API_INTERNAL_URL", "http://api:8080");
    vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://console.fixture.invalid");
    vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN", "");
    vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL", "");
    const fetch = vi.fn(async () => new Response("{}"));
    vi.stubGlobal("fetch", fetch);
    request.host = "attacker.invalid";
    await authenticatedGet("/api/auth/me");
    expect(fetch).toHaveBeenCalledWith("http://api:8080/api/auth/me", {
      headers: { Cookie: "swr_session=dummy-session" }, cache: "no-store",
    });
  });

  it("does not fetch or require a host without a session", async () => {
    request.session = undefined;
    request.host = "attacker.invalid";
    const fetch = vi.fn(); vi.stubGlobal("fetch", fetch);
    expect(await authenticatedGet("/api/auth/me")).toBeNull();
    expect(fetch).not.toHaveBeenCalled();
  });

  it("actually sends the validated Host and session cookie through the Node HTTP transport", async () => {
    request.host = "app.fixture.invalid";
    vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://console.fixture.invalid");
    vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN", "https://app.fixture.invalid");
    vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL", "2030-01-01T00:00:00Z");
    let calls = 0;
    const server = createServer((req, res) => {
      calls += 1;
      res.setHeader("Content-Type", "application/json");
      res.end(JSON.stringify({ host: req.headers.host, cookie: req.headers.cookie, path: req.url }));
    });
    await new Promise<void>((resolve, reject) => { server.once("error", reject); server.listen(0, "127.0.0.1", resolve); });
    try {
      vi.stubEnv("API_INTERNAL_URL", `http://127.0.0.1:${(server.address() as AddressInfo).port}`);
      for (const host of ["app.fixture.invalid", "console.fixture.invalid"]) {
        request.host = host;
        const response = await authenticatedGet("/api/auth/me");
        expect(await response?.json()).toEqual({ host, cookie: "swr_session=dummy-session", path: "/api/auth/me" });
      }
      for (const host of ["attacker.invalid", "app.fixture.invalid:444", ""]) {
        request.host = host;
        await expect(authenticatedGet("/api/auth/me")).rejects.toThrow("host");
      }
      expect(calls).toBe(2);
    } finally {
      await new Promise<void>((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
    }
  });
});
